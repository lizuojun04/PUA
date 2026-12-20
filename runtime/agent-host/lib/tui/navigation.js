import { sessionTools } from './session-tools.js';
import { cancel, option } from './ui.js';
import { tableRows } from './catalog.js';

export function sidebar(app) {
  const all = app.recent.filter((s) => s.backendId === app.agent);
  const archived = all.filter((s) => s.archived);
  const showArchive = app.archived && archived.length > 0;
  const sessions = showArchive ? archived : all.filter((s) => !s.archived);
  const actions = [
    ['host', app.host, 'Switch host'],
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
        return ['agent', b.label, via, b.id];
      }),
    ['workspace', 'Workspace', 'Choose folder'],
    ['new', '+ New chat', app.current?.label],
    [
      'resume',
      'Recent · ' + (all.length - archived.length),
      showArchive ? 'Back to recent' : 'Browse sessions',
      app.agent,
    ],
    ...(archived.length
      ? [['archives', 'Archived · ' + archived.length, showArchive ? 'Viewing archive' : 'Show archived']]
      : []),
  ];
  return [
    ...actions.map(([action, title, detail, agent]) => ({ title, detail, value: { action, agent } })),
    ...tableRows(sessions, app.agents),
  ];
}

const groups = {
  'Agents & connections': ['agents', 'login', 'args', 'channel', 'mcp', 'host', 'hosts'],
  Chat: ['new', 'workspace', 'resume', 'switch', 'search', 'model', 'permissions', 'images', 'files', 'open'],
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

export async function navigation(ui, commands) {
  for (;;) {
    const group = await ui.choose('PUA', [...Object.keys(groups).map((g) => option(g, g)), option('Exit', 'exit')]);
    if (group === 'exit') return group;
    try {
      return await ui.choose(
        group,
        groups[group].map((key) => option(commands[key], key)),
      );
    } catch (e) {
      if (e !== cancel) throw e;
    }
  }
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
