import { form, field, choice } from './form.js';
import { open } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, resolve } from 'node:path';
import { option, items } from './ui.js';
import { Transcript } from './transcript.js';

export const sessionTools = {
  native: 'Agent commands',
  upload: 'Upload a local file',
  goal: 'Manage session goal',
  workers: 'Subagents & background tasks',
  review: 'Request a second opinion',
  account: 'Account & limits',
  init: 'Initialize workspace instructions',
  servers: 'Session MCP servers',
  release: 'Close live sessions',
};

async function uploadFile(app, input) {
  const path = resolve(homedir(), input.replace(/^~\//, ''));
  const file = await open(path, 'r');
  try {
    const info = await file.stat();
    if (!info.isFile()) throw Error('Select a regular file');
    await app.ui.confirm('Upload to ' + app.host + '?', path + '\n→ ' + app.cwd + '/.pua/uploads/');
    // Match the graphical client's chunks so base64 fits the Host frame.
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
  const { ui, log, caps } = app;
  switch (name) {
    case 'upload':
      return uploadFile(app, arg || (await ui.prompt('Local file · absolute path or relative to ~')));
    case 'native': {
      const { commands } = await app.call('commands');
      caps.commands = commands;
      const row = await ui.choose(
        'Agent commands',
        commands.map((c) => option(c.name, c, c.description || c.argumentHint)),
      );
      ui.send({ insert: '/agent:' + row.name.replace(/^\//, '') + ' ' });
      return;
    }
    case 'init':
      await ui.confirm('Initialize instructions in ' + app.cwd + '?');
      return app.call('init');
    case 'account':
      return ui.view('Account & limits', await app.call('account'), 'code:json');
    case 'goal': {
      const budget = String(log.goal?.tokenBudget || '');
      const set = (objective, budget) =>
        app.call('goal', { action: 'set', objective, tokenBudget: budget ? Number(budget) : undefined });
      if (arg) return set(arg, await ui.prompt('Token budget · optional', budget));
      return ui.menu(
        'Session goal',
        items({ set: 'Set goal', pause: 'Pause', resume: 'Resume', clear: 'Clear goal' }),
        async (action) => {
          if (action === 'clear') await ui.confirm('Clear goal?');
          if (action !== 'set') return app.call('goal', { action });
          return form(ui, {
            title: 'Set goal',
            values: { objective: log.goal?.objective || '', budget },
            fields: [field('objective', 'Goal', '', { multiline: true }), field('budget', 'Token budget', 'Optional')],
            submit: (v) => set(v.objective, v.budget),
          });
        },
        log.goal?.objective || '',
      );
    }
    case 'review': {
      const agents = app.agents.filter((b) => b.installed && b.id !== app.agent);
      if (!agents.length) throw Error('No other agent available');
      return form(ui, {
        title: 'Review · ' + app.cwd,
        save: 'Request review',
        values: { backend: agents[0].id, focus: arg || '' },
        fields: [
          choice('backend', 'Reviewer', Object.fromEntries(agents.map((a) => [a.id, a.label]))),
          field('focus', 'Focus', 'Optional', { multiline: true }),
        ],
        async submit({ backend, focus }) {
          await ui.confirm('Share this conversation with ' + backend + ' for review?', app.cwd);
          return app.call('review', { backend, messages: log.messages(), focus });
        },
      });
    }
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
        [
          ...live.map((s) => option(s.title || s.key, s.key, s.status)),
          option('Close all sessions on this host', null),
        ],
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
  return ui.menu(
    row.description || agentId || taskId,
    [
      option('Details', 'details'),
      ...(agentId && caps.subagentHistory ? [option('History', 'history')] : []),
      ...(taskId ? [option('Output', 'output')] : []),
      ...(row.status === 'running' ? [option('Stop', 'stop')] : []),
    ],
    async (op) => {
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
          history.rows.map((r) => [r.text, r.body].filter(Boolean).join('\n')).join('\n\n'),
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
