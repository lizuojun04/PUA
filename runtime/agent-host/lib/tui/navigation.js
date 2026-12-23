import { sessionTools } from './session-tools.js';
import { option } from './ui.js';
import { orderSessions } from './sessions.js';
import { tableRows } from './catalog.js';

export function sidebar(app) {
  const all = app.recent.filter((s) => s.backendId === app.agent);
  const byName = app.settings.sessionOrder === 'name';
  const archived = all.filter((s) => s.archived);
  const showArchive = app.archived && archived.length > 0;
  const sessions = showArchive ? archived : all.filter((s) => !s.archived);
  const actions = [
    ['host', app.host, 'Switch host'],
    ['hive', 'Hive', 'Rooms & activity'],
    ['menu', 'Menu', 'Settings & more'],
    ...app.agents
      .filter((b) => b.installed)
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
        return ['agent', b.label, b.maintenance || (available ? '↑ ' : '') + via, b.id];
      }),
    ['workspace', 'Workspace', 'Choose folder'],
    ['new', 'New chat', app.current?.label],
    [
      'resume',
      (byName ? 'Name · ' : 'Recent · ') + (all.length - archived.length),
      showArchive ? 'Back to sessions' : byName ? 's Sort by time' : 's Sort by name',
      app.agent,
    ],
    ...(archived.length
      ? [['archives', 'Archived · ' + archived.length, showArchive ? 'Viewing archive' : 'Show archived']]
      : []),
  ];
  return [
    ...actions.map(([action, title, detail, agent]) => ({ title, detail, value: { action, agent } })),
    ...tableRows(orderSessions(sessions, app.settings.sessionOrder), app.agents),
  ];
}

const groups = {
  'Agents & connections': ['agents', 'login', 'args', 'channel', 'mcp', 'host', 'hosts'],
  Chat: ['new', 'workspace', 'resume', 'switch', 'search', 'model', 'effort', 'permissions', 'images', 'files', 'open'],
  'Current session': [
    'status',
    'trajectory',
    'answer',
    'stop',
    'queue',
    'usage',
    ...Object.keys(sessionTools),
    'rename',
    'fork',
    'compact',
    'copy',
    'export',
    'handoff',
    'skills',
    'instructions',
    'tools',
    'diff',
  ],
  'Jobs & collaboration': ['dashboard', 'jobs', 'logs', 'hive', 'tasks', 'links'],
  'Settings & windows': ['settings', 'profile', 'layout', 'restore', 'doctor', 'update', 'help'],
};

export function navigation(ui, commands, run = (name) => name) {
  const rows = [...Object.keys(groups).map((g) => option(g, g)), option('Exit', 'exit')];
  return ui.menu('PUA', rows, (group) => {
    if (group === 'exit') return run(group);
    return ui.menu(
      group,
      groups[group].map((key) => option(commands[key], key)),
      run,
    );
  });
}

export function trajectory(log) {
  const steps = [];
  for (const row of log.rows) {
    if (row.kind === 'user') steps.push('## ' + row.text.split('\n')[0]);
    if (row.kind === 'tool' || row.kind === 'error') {
      const mark = row.failed || row.kind === 'error' ? '×' : row.done ? '✓' : '●';
      steps.push(mark + ' ' + row.text + (row.body ? '\n\n```text\n' + row.body + '\n```' : ''));
    }
  }
  return steps.join('\n\n') || 'No steps yet';
}
