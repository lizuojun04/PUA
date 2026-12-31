import { form, field, choice } from './form.js';
import { open } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, resolve } from 'node:path';
import { grouped, option, items } from './ui.js';
import { Transcript } from './transcript.js';

export { sessionTools } from '../agents/command-actions.js';

export function offered(app, name) {
  const caps = app.caps;
  if (!app.key && app.agent && ['model', 'effort', 'permissions'].includes(name)) return true;
  if (name === 'fork' || name === 'rename') return !!caps?.actions?.includes(name);
  if (!caps) return !['init', 'compact', 'goal', 'account', 'configure'].includes(name);
  switch (name) {
    case 'init':
    case 'compact':
    case 'account': return !!caps[name];
    case 'configure': return !!caps.configuration?.some(c => !c.primary);
    case 'goal': return !!caps.goalActions?.length;
    case 'workers': return caps.tasks || caps.subagents || app.log?.workers?.size > 0;
    case 'permissions': return !!caps.modes?.options?.length;
    case 'effort': return !!(caps.effort?.levels?.length ||
      (app.current?.activeChannel && app.current?.features?.channelEffortLevels?.length));
    case 'model': return !!(caps.models?.options?.length || caps.catalogPending || offered(app, 'effort'));
    case 'servers': return !!caps.inventory && (!caps.inventorySections || caps.inventorySections.includes('mcpServers'));
    case 'skills': return !!caps.inventory && (!caps.inventorySections || caps.inventorySections.some(s => s === 'skills' || s === 'subagents'));
    case 'instructions': return !!caps.inventory && (!caps.inventorySections || caps.inventorySections.includes('instructionFiles'));
    default: return true;
  }
}


async function uploadFile(app, input) {
  const path = resolve(homedir(), input.replace(/^~\//, ''));
  const file = await open(path, 'r');
  try {
    const info = await file.stat();
    if (!info.isFile()) throw Error('Select a regular file');
    await app.ui.confirm('Upload to ' + app.host + '?', path + '\n→ ' + app.cwd + '/.pua/uploads/');
    const buffer = Buffer.alloc(Math.min(info.size, 2 * 1024 * 1024));
    let offset = 0,
      upload;
    for (;;) {
      const { bytesRead } = await file.read(buffer, 0, Math.min(buffer.length, info.size - offset));
      if (!bytesRead && offset < info.size) throw Error('Local file changed during upload');
      offset += bytesRead;
      const more = offset < info.size;
      const result = await app.call('put-file', {
        name: basename(path),
        data: buffer.toString('base64', 0, bytesRead),
        upload,
        more,
      });
      if (!more) return app.ui.send({ insert: '@' + JSON.stringify(result.path) + ' ' });
      upload = result.upload;
    }
  } finally {
    await file.close();
  }
}

export async function sessionTool(app, name, arg) {
  const { ui, log } = app;
  switch (name) {
    case 'upload':
      return uploadFile(app, arg || (await ui.prompt('Local file · absolute path or relative to ~')));
    case 'init':
      await ui.confirm('Initialize instructions in ' + app.cwd + '?');
      return app.call('init');
    case 'account':
      return ui.view('Account & limits', await app.call('account'), 'code:json');
    case 'configure': {
      const fields = app.caps.configuration?.filter(c => !c.primary) ?? [];
      if (!fields.length) return ui.notice('No additional session options reported');
      return ui.menu('Session configuration', fields.map(f =>
        option(f.label, f, f.options?.find(o => o.id === f.current)?.label ?? String(f.current))), async field => {
        const options = field.options ?? [{ id: true, label: 'On' }, { id: false, label: 'Off' }];
        const value = await ui.choose(field.label, options.map(o =>
          option((o.id === field.current ? '✓ ' : '  ') + o.label, o.id,
            [o.group, o.description].filter(Boolean).join(' · '))), field.description);
        if (value !== field.current) await app.call('configure', { option: field.id, value });
      });
    }
    case 'goal': return sessionGoal(app, arg.trim());
    case 'servers': {
      const { mcpServers = [] } = await app.call('inventory');
      return ui.menu(
        'Session MCP',
        mcpServers.map((s) => option(s.name, s, s.status)),
        (row) => serverActions(app, row),
      );
    }
    case 'workers': {
      return ui.menu(
        'Subagents & background tasks',
        [...log.workers.values()]
          .filter((w) => !w.hidden)
          .map((w) => option(w.description || w.agentId || w.taskId, w, w.status)),
        (row) => workerActions(app, row),
      );
    }
    case 'release': {
      const { live } = await app.call('list', { only: [] });
      return ui.menu(
        'Close live sessions',
        grouped(
          live.map(s => option(s.title || s.key, s.key, s.status)),
          [option('Close all sessions on this host', null)],
        ),
        async (key) => {
          await ui.confirm(
            'Close ' + (key || 'all sessions') + ' on ' + app.host + '?',
            'This affects all attached devices.',
          );
          if (key) await app.call('close', { key });
          else await app.call('close-all');
          for (const [agent, chat] of app.link.lastChats || []) {
            if (!key || key === chat.key) app.link.lastChats.delete(agent);
          }
          if (!key || key === app.key) app.home();
          return app.refresh();
        },
      );
    }
  }
}

function serverActions(app, row) {
  const { ui, caps } = app;
  return ui.menu(
    row.name,
    [
      option('Details', 'details'),
      ...(caps.mcpReconnect ? [option('Reconnect', 'reconnect')] : []),
      ...(caps.mcpToggle ? [option('Enable', 'enable'), option('Disable', 'disable')] : []),
    ],
    async (action) => {
      if (action === 'details') return ui.view(row.name, row, 'code:json');
      await ui.confirm(action + ' · ' + row.name + '?');
      if (action === 'reconnect') return app.call('mcp-reconnect', { server: row.name });
      return app.call('mcp-toggle', { server: row.name, enabled: action === 'enable' });
    },
  );
}

function workerActions(app, row) {
  const { ui, caps } = app;
  const { agentId, taskId } = row;
  const lane = app.log.lanes.get(row.parentCallId);
  return ui.menu(
    row.description || agentId || taskId,
    [
      option('Details', 'details'),
      ...(lane ? [option('Trajectory', 'lane')] : []),
      ...(agentId && caps.subagentHistory ? [option('History', 'history')] : []),
      ...(taskId ? [option('Output', 'output')] : []),
      ...(['running', 'requires_action'].includes(row.status) && row.canStop !== false ? [option('Stop', 'stop')] : []),
    ],
    async (op) => {
      if (op === 'lane') return ui.view('Trajectory · ' + agentId, lane.rows.map(r => [r.text, r.progress, r.body, r.imageLabel].filter(Boolean).join('\n')).join('\n\n'));
      if (op === 'details') return ui.view('Details', row, 'code:json');
      if (op === 'output') {
        const { text } = await app.call('task-output', { taskId });
        return ui.view('Output', text || row.output || '', 'code:txt');
      }
      if (op === 'stop') {
        await ui.confirm('Stop ' + (agentId || taskId) + '?');
        return agentId ? app.call('subagent-stop', { agentId }) : app.call('task-stop', { taskId });
      }
      let window;
      for (;;) {
        const page = await app.call('subagent-history', { agentId, window });
        const history = new Transcript();
        history.apply({ events: page.events.map(({ parentCallId, ...event }) => event) });
        await ui.view(
          'History · ' + agentId,
          history.rows.map((r) => [r.text, r.body, r.imageLabel].filter(Boolean).join('\n')).join('\n\n'),
        );
        if (
          !page.hasOlder ||
          !(await ui.choose('Earlier activity', [option('Back', false), option('Load earlier', true)]))
        )
          return;
        window = { count: 50, skipFromStart: page.skippedFromStart, sourceCursor: page.sourceCursor };
      }
    },
  );
}

const goalLabels = { get: 'Refresh goal', set: 'Set goal', replace: 'Replace goal', next: 'Queue goal',
  pause: 'Pause', resume: 'Resume', cancel: 'Cancel goal', clear: 'Clear goal' };

async function sessionGoal(app, arg) {
  const { ui, log, caps } = app;
  const actions = caps?.goalActions ?? [];
  if (!actions.length) throw Error('No goal controls reported by this session.');
  const edit = log.goal && actions.includes('replace') ? 'replace' : 'set';
  const run = async (action, objective) => {
    if (!actions.includes(action)) throw Error('Goal action unavailable: ' + action);
    if (action === 'clear' || action === 'cancel') await ui.confirm(goalLabels[action] + '?');
    if (!['set', 'replace', 'next'].includes(action)) return app.call('goal', { action });
    if (objective) return app.call('goal', { action, objective });
    const budget = caps.goalBudget && action === 'set';
    return form(ui, {
      title: goalLabels[action],
      values: { objective: action === 'next' ? '' : log.goal?.objective || '', budget: String(log.goal?.budget?.tokenBudget ?? '') },
      fields: [field('objective', 'Goal', '', { multiline: true }), ...(budget ? [field('budget', 'Token budget', 'Optional')] : [])],
      submit: v => app.call('goal', { action, objective: v.objective, ...(budget && v.budget && { tokenBudget: Number(v.budget) }) }),
    });
  };
  if (!arg) {
    const choices = actions.filter(action => {
      if (['clear', 'cancel', 'replace'].includes(action)) return !!log.goal;
      if (action === 'pause') return log.goal?.phase === 'active';
      if (action === 'resume') return ['paused', 'blocked'].includes(log.goal?.phase);
      return true;
    });
    if (!choices.length) return ui.notice('No goal actions available');
    return ui.menu('Session goal', items(Object.fromEntries(choices.map(k => [k, goalLabels[k]]))),
      action => run(action), log.goal?.objective || '');
  }
  if (arg === 'edit') return run(edit);
  if (Object.hasOwn(goalLabels, arg)) return run(arg);
  const match = /^(replace|next)\s+([\s\S]+)$/.exec(arg);
  return match ? run(match[1], match[2]) : run('set', arg);
}
