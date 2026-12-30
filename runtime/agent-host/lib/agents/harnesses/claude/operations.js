import { action, done, panel, resourcePanel, text } from '../../session-panels.js';

export function panels({ query }, { idle, refresh }) {
  if (!query) return [];
  const apis = query();
  const commands = [];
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
  const value = data.value;
  if (value === null) return { type: 'goal.change', operation: 'clear', parentCallId };
  return { type: 'goal.change', operation: 'update', parentCallId, goal: {
    id: String(value.set_at), objective: value.condition, phase: 'active',
    iterations: value.iterations, lastReason: value.last_reason,
  } };
}
