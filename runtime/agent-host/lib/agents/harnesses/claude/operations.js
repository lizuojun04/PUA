import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { cleanAgentDiagnostic } from '../../diagnostics.js';
import { settings } from './settings.js';
import { action, done, panel, resourcePanel, text } from '../../session-panels.js';

export function panels({ query, doctor, hasBuiltin }, { idle, refresh }) {
  if (!query) return [];
  const apis = query();
  const commands = settings(query, { idle, refresh });
  if (doctor && hasBuiltin('doctor')) commands.push(panel('diagnostics', 'Claude Code doctor', () => ({
    title: 'Claude Code doctor', components: [text('Scope', 'Reads installation and workspace settings on this host.')],
    actions: [action('run', 'Run diagnostics')],
  }), async ({ cwd, signal }) => {
    const { stdout, stderr } = await promisify(execFile)(doctor.file, ['doctor'], { cwd, signal, env: doctor.env });
    return { title: 'Claude Code doctor', components: [text('Diagnostics', cleanAgentDiagnostic(stdout + stderr))] };
  }));
  if (hasBuiltin?.('focus') && apis.applyFlagSettings) {
    const set = async mode => {
      if (!idle()) return done('Wait for an idle session.');
      await query().applyFlagSettings({ viewMode: mode === 'on' ? 'focus' : 'default' });
      return done('Focus view ' + mode);
    };
    commands.push({ name:'focus', argumentHint:'[on|off]', description:'Claude focus view', panel: {
      open: ({ args }) => ['on','off'].includes(args) ? set(args) : {
        title: 'Focus view', components: [text('Scope', 'In focus mode Claude assumes you see only the final response.')],
        actions: [action('on','Focus'), action('off','Default')],
      },
      action: ({ action }) => set(action),
    } });
  }
  if (apis.readMcpResource) commands.push(resourcePanel((server, uri) => query().readMcpResource(server, uri)));
  if (apis.backgroundTasks) commands.push(panel('background', 'Move foreground tasks to the background', () => ({
    title: 'Run in background', components: [text('Scope', 'Moves currently running foreground tasks into the background.')],
    actions: [action('move', 'Move all running tasks', 'Let this turn continue while tasks finish?')],
  }), async () => done(await query().backgroundTasks() ? 'Tasks moved to background.' : 'No matching task.')));
  const actions = [
    ['reloadSkills', 'Skills', 'skills'],
    ['reloadPlugins', 'Plugins', 'plugins'],
    ['reloadOutputStyles', 'Output styles', 'available_output_styles'],
  ].filter(([id]) => typeof apis[id] === 'function');
  if (actions.length) commands.push(panel('reload-components', 'Reload session components', () => ({
    title: 'Reload from disk', components: [], actions: actions.map(([id, label]) => action(id, label)),
  }), async ({ action: id }) => {
    if (!idle()) return done('Wait for an idle session before reloading.');
    const force = id === 'force';
    const [method, label, key] = actions.find(([k]) => k === (force ? 'reloadPlugins' : id));
    const result = method === 'reloadPlugins'
      ? await query().reloadPlugins({ holdOnCacheImpact: !force, refuseIfBusy: true })
      : await query()[method]();
    if (result.held) return { title: label, components: [text('Reload paused', 'The available tools would change.')],
      actions: [action('force', 'Reload anyway', 'This will invalidate the prompt cache. Continue?')] };
    await refresh();
    return { title: label, components: [
      text('Reloaded', result[key].map(entry => entry.name ?? entry).join('\n') || 'None'),
      ...(result.error_count ? [text('Errors', String(result.error_count))] : []),
    ] };
  }));
  return commands;
}

export function hook({ data, parentCallId }) {
  const event = { type: 'native.message', nativeKind: 'hook', nativeId: data.hook_id,
    label: data.hook_name || data.hook_event, parentCallId };
  return { ...event, phase: data.outcome ?? 'running',
    text: data.output || [data.stdout, data.stderr].filter(Boolean).join('\n') || data.hook_event };
}

export function install({ data }) {
  return { type: 'native.message', nativeKind: 'plugin', nativeId: data.name,
    label: 'Plugin', phase: data.status, text: [data.name, data.error].filter(Boolean).join('\n') || data.status };
}

export function goal({ data, parentCallId }) {
  if (data.local_command_run) {
    const output = data.message.content.find(block => block.type === 'text')?.text ?? '';
    if (/^(Goal cleared:|No goal set[.])/.test(output)) return { type: 'goal.change', operation: 'clear' };
    const objective = /^Goal set: (.+)$/s.exec(output)?.[1] ?? /^Goal active: (.+) \(not yet evaluated\)$/s.exec(output)?.[1];
    if (objective) return { type: 'goal.change', operation: 'update',
      goal: { id: data.session_id, objective, phase: 'active' } };
    return;
  }
  const value = data.value;
  if (value === null) return { type: 'goal.change', operation: 'clear', parentCallId };
  return { type: 'goal.change', operation: 'update', parentCallId, goal: {
    id: data.session_id, objective: value.condition, phase: 'active',
    iterations: value.iterations, lastReason: value.last_reason,
  } };
}
