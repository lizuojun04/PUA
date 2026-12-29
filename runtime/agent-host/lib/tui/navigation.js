import { availableAgent } from './labels.js';
import { grouped, option } from './ui.js';
import { orderSessions } from './sessions.js';
import { tableRows } from './catalog.js';

export function sidebar(app) {
  const all = app.recent.filter((s) => s.backendId === app.agent);
  const byName = app.settings.sessionOrder === 'name';
  const archived = all.filter((s) => s.archived);
  const showArchive = app.archived && archived.length > 0;
  const sessions = showArchive ? archived : all.filter((s) => !s.archived);
  const watch = app.link?.catalogWatches?.get(app.agent);
  const count = all.length - archived.length;
  const loading = !count && watch?.loading;
  const total = count || (watch?.error ? '!' : loading ? '' : 0);
  const actions = [
    ['host', app.host, 'switch'],
    ['hive', 'Hive', 'Agent status'],
    ['menu', 'Menu', 'Settings & more'],
    ...app.agents
      .filter((b) => availableAgent(b))
      .map((b) => {
        const channel = b.activeChannel;
        const via = channel
          ? channel.name + (channel.transport === 'direct' ? ' · Direct' : ' · Gateway')
          : b.apiKey
            ? 'API key'
            : b.custom
              ? b.status
              : 'Official sign-in';
        const available = app.link?.updates?.get(b.id)?.available;
        const job = app.link?.jobs?.find(j => j.backend === b.id);
        const progress = job && [job.kind, job.stage, Number.isFinite(job.percent) && job.percent + '%'].filter(Boolean).join(' · ');
        const health = b.status === 'degraded' ? 'Retrying · ' + via : undefined;
        return ['agent', b.label, progress || b.maintenance || health || (available ? '↑ ' : '') + via, b.id];
      }),
    ['workspace', 'Workspace', 'Choose folder'],
    ['new', 'New chat', app.current?.label],
    [
      'resume',
      (byName ? 'Name · ' : 'Recent · ') + total,
      watch?.error ? 'Refresh failed' : showArchive ? 'Back to sessions' : byName ? 's Sort by time' : 's Sort by name',
      app.agent,
    ],
    ...(archived.length
      ? [['archives', 'Archived · ' + archived.length, showArchive ? 'Viewing archive' : 'Show archived']]
      : []),
  ];
  return [
    ...actions.map(([action, title, detail, agent]) => ({
      title, detail, value: { action, agent },
      ...(action === 'resume' && loading && { loading: true }),
    })),
    ...tableRows(orderSessions(sessions, app.settings.sessionOrder), app.agents),
  ];
}

const menu = grouped([
  option('  Agents', 'agents'),
  option('󰒍  Model channels', 'channel'),
  option('  MCP', 'mcp'),
  option('  Profiles', 'profile'),
], [
  option('  Windows', 'windows'),
  option('  Settings', 'settings'),
  option('  Maintenance', 'maintenance'),
], [
  option('  Help', 'help'),
  option('󰈆  Exit', 'exit'),
]);

export function navigation(ui, commands, run = (name) => name) {
  return ui.menu('PUA', menu, (key) => {
    if (key === 'windows') return ui.menu('Windows', [
      option(commands.open, 'open'),
      option(commands.layout, 'layout'),
      option(commands.restore, 'restore'),
      option(commands.titles, 'titles'),
    ], run);
    if (key === 'maintenance') return ui.menu('Maintenance', [
      option(commands.doctor, 'doctor'),
      option(commands.update, 'update'),
    ], run);
    return run(key);
  });
}

export function trajectory(log) {
  const steps = [];
  for (const row of log.rows) {
    if (row.kind === 'goal') steps.push('## Goal · ' + row.text.split('\n')[0]);
    if (row.kind === 'user') steps.push('## ' + row.text.split('\n')[0]);
    if (row.kind === 'plan' && row.items.length) {
      steps.push(row.items.map(({ status, content }) =>
        (status === 'completed' ? '✓ ' : status === 'in_progress' ? '› ' : ' ') + content).join('\n'));
    }
    if (['meta', 'completion', 'warning'].includes(row.kind) && row.text) steps.push(row.text);
    if (row.kind === 'tool' || row.kind === 'error') {
      const mark = row.failed || row.kind === 'error' ? '×' : row.done ? '✓' : '●';
      steps.push(mark + ' ' + row.text + (row.progress ? ' · ' + row.progress : '') + (row.body ? '\n\n```text\n' + row.body + '\n```' : ''));
      if (row.imageLabel) steps.push(row.imageLabel);
    }
  }
  return steps.join('\n\n') || 'No steps yet';
}
