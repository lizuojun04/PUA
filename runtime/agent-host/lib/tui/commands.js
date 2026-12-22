import { effortLabel, permissionOption } from './labels.js';
import { editChannel } from './channel-form.js';
import { applyChannelEffort } from './dsh-effort.js';
import { form, choice, field } from './form.js';
import { sessionTool, sessionTools } from './session-tools.js';
import { changeSession, sessionOptions } from './session-options.js';
import { pickSession } from './catalog.js';
import { copyReply } from './clipboard.js';
import { cancel, option, items } from './ui.js';
import { read, update, openPane, saveLayout, restore, pane } from './config.js';
import { history, sessionRows, pickWorkspace, browse, handoff, respond } from './sessions.js';
import { trajectory } from './navigation.js';
import { agents, channels, mcp, login, launchArgs } from './manage.js';
import { hive } from './hive.js';
import { hosts, hiveLinks, dashboard, jobs, profiles } from './work.js';

export const commands = {
  new: 'Start a new chat',
  sessions: 'Toggle sessions sidebar · F2',
  details: 'Toggle details sidebar · F3',
  resume: 'Resume a session',
  switch: 'Switch session · Ctrl+K',
  search: 'Search message history',
  agent: 'Choose an agent',
  workspace: 'Choose workspace',
  model: 'Model and effort',
  effort: 'Thinking effort',
  channel: 'Model channels',
  permissions: 'Permission mode',
  answer: 'Answer a question or approval',
  stop: 'Stop current turn',
  queue: 'Pending inputs',
  status: 'Session details',
  trajectory: 'Trajectory',
  args: 'Launch arguments',
  usage: 'Context and cost',
  fork: 'Branch this conversation',
  rename: 'Rename session',
  compact: 'Compact context',
  copy: 'Copy the last assistant reply',
  export: 'Export Markdown',
  handoff: 'Hand off to another agent',
  agents: 'Manage agents',
  login: 'Sign in',
  mcp: 'Connectors and MCP',
  skills: 'Skills',
  instructions: 'Edit instructions',
  files: 'Browse and reference files',
  images: 'Attach or remove images',
  diff: 'Inspect changes',
  tools: 'Expand or collapse tools',
  dashboard: 'All hosts, chats and jobs',
  host: 'Switch host',
  hosts: 'Manage SSH hosts',
  jobs: 'Run and manage jobs',
  logs: 'Job logs',
  hive: 'Multi-agent collaboration',
  links: 'Background Hive links',
  tasks: 'Hive tasks',
  ...sessionTools,
  open: 'Open window or split',
  layout: 'Save tmux layout',
  restore: 'Restore layout',
  profile: 'Save and open profiles',
  settings: 'Preferences',
  theme: 'Colors',
  keys: 'Keyboard shortcuts',
  doctor: 'Check environment',
  update: 'Update PUA from an extracted release',
  help: 'Commands and shortcuts',
  exit: 'Leave this window',
};

export async function openTarget(app, t, open = false) {
  if (!open) return app.open(t);
  const how = await app.ui.choose(
    'Open in',
    items({ current: 'Current window', window: 'New tmux window', right: 'Split to the right', down: 'Split below' }),
  );
  if (how === 'current') return app.open(t);
  if (!pane) throw Error('Run PUA in tmux to use windows and splits');
  await openPane({ host: app.link.alias, ...t }, how);
}
async function switcher(app, name, arg) {
  if (app.link.closed) {
    await app.selectHost(app.link.alias);
    app.home();
  }
  if (name !== 'search') {
    let selected;
    for (;;) {
      selected = await pickSession(app, name, arg, selected);
      const { value, open, options } = selected;
      try {
        if (options) return await sessionOptions(app, value);
        return await openTarget(app, value, open);
      } catch (e) {
        if (e !== cancel) throw e;
      }
    }
  }
  await app.refresh();
  let rows = await history(app.link, app.agents, app.live);
  if (name === 'search') {
    const query = (arg || (await app.ui.prompt('Search message text'))).toLowerCase();
    const matches = [];
    for (const row of rows) {
      let events;
      let before;
      do {
        const page = row.key
          ? await app.call('attach', { key: row.key })
          : await app
              .call('preview', { sessionId: row.sessionId, backend: row.backendId, cwd: row.cwd, before })
              .catch(() => null);
        events = page?.events || [];
        if (events.some((e) => (e.text || e.blocks?.map((b) => b.text).join('') || '').toLowerCase().includes(query))) {
          matches.push(row);
          break;
        }
        before = page?.next;
      } while (before);
    }
    rows = matches;
  }
  return app.ui.menu(
    'Switch session',
    sessionRows(rows),
    ({ value, open }) => openTarget(app, value, open),
    'Enter open · Ctrl+O window or split',
    {},
    { allowOpen: true },
  );
}
async function preference(app, key) {
  const { ui, settings } = app;
  const patch = {};
  if (key === 'settings') {
    return ui.menu(
      'Settings',
      items({
        startup: 'Startup',
        theme: 'Colors',
        keys: 'Key bindings',
        mouse: 'Mouse capture',
        titles: 'tmux window titles',
        limits: 'Host session limits',
      }),
      (selected) => preference(app, selected),
    );
  }
  if (key === 'startup') {
    const id = await ui.choose('Start in', [
      option('New chat', null),
      ...app.agents.filter((b) => b.installed).map((b) => option(b.label, b.id)),
    ]);
    update(app.prefs, { auto: !!id, defaultAgent: id });
    return;
  }
  if (key === 'limits') {
    const { maxLive, idleMinutes } = await app.call('settings');
    return form(ui, {
      title: 'Host session limits · ' + app.host,
      values: { max: String(maxLive), idle: String(idleMinutes) },
      fields: [
        choice(
          'max',
          'Maximum live sessions',
          Object.fromEntries(Array.from({ length: 8 }, (_, i) => [i + 1, String(i + 1)])),
        ),
        choice('idle', 'Idle minutes', { 0: 'Never', 5: '5', 10: '10', 30: '30', 60: '60' }),
      ],
      submit: (v) => app.call('settings', { maxLive: Number(v.max), idleMinutes: Number(v.idle) }),
    });
  }
  if (key === 'theme')
    patch.theme = await ui.choose('Colors', items({ terminal: 'Terminal', night: 'Tokyo Night', plain: 'Monochrome' }));
  if (key === 'keys') {
    const defaults = {
      'ctrl+k': 'switch',
      'ctrl+x': 'new',
      'ctrl+o': 'open',
      'ctrl+r': 'resume',
      'ctrl+l': 'agent',
      'ctrl+y': 'answer',
      'ctrl+t': 'tools',
    };
    const keys = [...'abcdefghijklmnopqrstuvwxyz'].filter((c) => c !== 'n' && c !== 'p').map((c) => 'ctrl+' + c);
    patch.keys = await form(ui, {
      title: 'Key bindings · enter command names without /',
      values: { ...(settings.keys || defaults) },
      fields: keys.map((combo) => field(combo, combo, defaults[combo] || 'Unassigned')),
      submit(v) {
        const custom = {};
        for (const combo of keys) {
          const name = v[combo]?.trim();
          if (!name) continue;
          if (!Object.hasOwn(commands, name)) throw Error('Unknown command · ' + combo + ' · ' + name);
          custom[combo] = name;
        }
        return custom;
      },
    });
  }
  if (key === 'titles' || key === 'mouse')
    patch[key] = await ui.choose(key, [option('Enabled', true), option('Disabled', false)]);
  update('settings', patch);
  Object.assign(settings, patch);
}
async function tune(app, name, arg) {
  const { ui } = app;
  if (!app.key) await app.open({ agent: app.agent || (await app.pickAgent()), cwd: app.cwd });
  const caps = await app.call('capabilities');
  const kind = name === 'permissions' ? 'mode' : name;
  const options = kind === 'effort' ? caps.effort?.levels : caps[kind + 's']?.options;
  if (kind === 'effort' && !options?.length) {
    if (app.agent === 'acp:dsh' && app.current?.activeChannel) {
      const all = await app.call('channels');
      const channel = all.channels.find((c) => c.id === app.current.activeChannel.id);
      if (!all.dshEffortLevels) throw Error('Update PUA Host to configure DSH thinking effort');
      if (!channel) throw Error('Channel no longer available');
      const model = caps.models?.options.find((o) => o.id === caps.models.current)?.label || app.modelName;
      const levels = channel.dshEfforts?.[model];
      if (levels?.length) return applyChannelEffort(app, channel.id, levels, arg);
      if (!arg) return editChannel(app, all, channel, model || channel.modelSlots?.default || channel.models[0]);
    }
    throw Error((app.current?.label || 'Agent') + ' does not expose thinking effort for this session');
  }
  const rows = (options || []).map((o) => {
    const id = o.id ?? o.model ?? o;
    if (kind === 'mode') {
      const [label, detail] = permissionOption(id, o.label, o.description);
      return option(label, id, detail);
    }
    return option(o.label || o.name || id, id, o.description);
  });
  if (kind === 'effort') {
    for (const row of rows) {
      row.label = effortLabel(row.value, row.label);
      row.detail = row.value === caps.effort.current ? '✓' : '';
    }
  }
  if (kind === 'model' && caps.effort?.levels?.length)
    rows.unshift(option('Thinking effort', null, caps.effort.current));
  if (!arg) return ui.menu(name, rows, apply);
  return apply(arg);
  async function apply(choice) {
    if (choice === null) return tune(app, 'effort');
    await app.call(kind, { [kind]: choice });
    app.caps = await app.call('capabilities');
    if (kind === 'model') app.log.model = app.caps.models?.current || choice;
    if (kind === 'effort' || kind === 'model') app.log.metrics.effort = app.caps.effort?.current;
  }
}
export async function command(app, name, arg) {
  const { ui, log } = app;
  if (!Object.hasOwn(commands, name)) return false;
  switch (name) {
    case 'copy':
      return copyReply(app);
    case 'exit':
      return ui.send({ quit: true });
    case 'sessions':
    case 'details':
      return ui.send({ panel: name });
    case 'help':
      return ui.view(
        'PUA',
        'F2 agents and sessions · Enter select · l options · F3 info and trajectory · Tab / Shift+Tab cycle panes\n\nj/k move · l or Enter open · h or Esc back · g/G first/last · Ctrl+O open in tmux\n\nEnter send or steer · Ctrl+S enqueue · Shift+Enter / Ctrl+J newline · Esc cancel / stop\n\nCtrl+N/P next / previous · Ctrl+L agent · Ctrl+X new chat · Ctrl+G editor · Ctrl+V clipboard · @ files · ! shell · F4 read chat · Shift+drag select\n\n' +
          'Reading: j/k line · b/f page · u/d half page · [/] previous/next prompt · c copy reply · g/G first/last · Ctrl+T toggle tools · q/Esc/F4 return\n\n' +
          Object.entries(commands)
            .map(([cmd, label]) => '- /' + cmd + '  ' + label)
            .join('\n'),
      );
    case 'settings':
    case 'theme':
    case 'keys':
      return preference(app, name);
    case 'new':
    case 'agent': {
      if (name === 'agent' || arg) app.agent = arg ? app.agentId(arg) : await app.pickAgent();
      app.defaults = {};
      app.cwd = read(app.prefs).base;
      app.home();
      return;
    }
    case 'resume':
    case 'switch':
    case 'search':
      return switcher(app, name, arg);
    case 'open':
      return openTarget(app, arg ? { agent: app.agentId(arg), cwd: app.cwd } : app.target, true);
    case 'layout':
      return saveLayout(arg || 'default');
    case 'restore':
      return restore(arg || 'default');
    case 'profile':
      return profiles(app, arg);
    case 'workspace':
      app.cwd = arg ? await app.path(arg) : await pickWorkspace(app);
      if (app.key) app.home();
      return;
    case 'agents':
      return agents(app, arg);
    case 'args':
      return launchArgs(app, arg ? app.agentId(arg) : app.agent);
    case 'trajectory':
      return ui.view('Trajectory', trajectory(log));
    case 'login':
      return login(app);
    case 'channel':
      return channels(app);
    case 'mcp':
      return mcp(app);
    case 'links':
      return hiveLinks(app);
    case 'dashboard':
      return dashboard(app);
    case 'host':
    case 'hosts':
      return hosts(app, name === 'hosts', arg);
    case 'logs':
    case 'jobs':
      return jobs(app, arg);
    case 'tasks':
    case 'hive':
      return hive(app, name === 'tasks');
    case 'files':
      return browse(app);
    case 'images': {
      const images = app.images.get(app.id) || [];
      return ui.menu(
        'Attachments',
        [
          option('Paste from clipboard', -1),
          option('Image path', -2),
          ...images.map((img, i) => option('Remove ' + img.name, i)),
        ],
        async (i) => {
          if (i === -1) return app.clipboard();
          if (i === -2) return app.image(await ui.prompt('Image path', '~/'));
          const { id } = images[i];
          app.removeImages(app.id, [id]);
          ui.send({ removeImage: id });
        },
      );
    }
    case 'diff':
      return ui.view(
        'Git changes',
        await app.call('git', { cwd: app.cwd || (await pickWorkspace(app)), diff: true }),
        'code:diff',
      );
    case 'tools':
      return ui.send({ toggle: true });
    case 'doctor':
      return ui.view(
        'PUA · ' + app.host,
        {
          version: app.version,
          host: app.host,
          tmux: !!pane,
          agents: app.agents.map(({ id, status, path }) => ({ id, status, path })),
          live: app.live.length,
          limits: await app.call('settings'),
          diagnostics: [...log.diagnostics.values()],
        },
        'code:json',
      );
    case 'update': {
      const pkg = arg || (await ui.prompt('Local directory containing the extracted pua-cli package'));
      await ui.confirm('Run the installer from this trusted package on the TUI computer?', pkg);
      const { exec } = await import('./config.js');
      return ui.view('Installer', (await exec('sh', [pkg + '/install.sh'])).stdout);
    }
    case 'model':
    case 'effort':
    case 'permissions':
      return tune(app, name, arg);
    case 'status':
      return ui.view(
        'Info',
        [
          '# ' + (log.title || 'New chat'),
          'Host · ' + app.host,
          'Agent · ' + (app.current?.label || '—'),
          'Workspace · ' + (app.cwd || '—'),
          'Channel · ' + (app.current?.activeChannel?.name || 'Official sign-in'),
          'Model · ' + (app.modelName || 'Default'),
          'Thinking effort · ' + (app.effortName || 'n/a'),
          'Status · ' + (app.busy ? 'Working' : log.status || 'Ready'),
          ...[log.context, log.cost].filter(Boolean).map((v) => JSON.stringify(v)),
          ...(log.diagnostics.size ? ['## Diagnostics', ...log.diagnostics.values()] : []),
        ].join('\n\n'),
      );
  }
  if (!app.key && name !== 'release') throw Error('Open a session first');
  if (Object.hasOwn(sessionTools, name)) return sessionTool(app, name, arg);
  switch (name) {
    case 'answer':
      return respond(app);
    case 'queue':
      return ui.view('Queued messages', log.queued.map((r) => r.text).join('\n\n'));
    case 'stop':
      return app.stop();
    case 'compact':
      return app.call('compact');
    case 'usage':
      return ui.view(
        'Usage',
        { cost: log.cost, context: app.caps.context ? await app.call('context', { detail: 'full' }) : log.context },
        'code:json',
      );
    case 'handoff':
      return handoff(app, arg);
    case 'export': {
      const path = arg || (await ui.prompt('Export to · ' + app.host, app.cwd + '/chat.md'));
      await app.call('export', { path, text: log.markdown() });
      return ui.notice('Saved · ' + path);
    }
    case 'rename':
    case 'fork':
      return changeSession(app, { ...app.target, title: log.title }, name, arg);
    case 'skills': {
      const { skills = [], subagents = [] } = await app.call('inventory');
      const paths = await app.call('skill-files', { cwd: app.cwd });
      return ui.menu(
        'Skills & subagents',
        [
          ...[...skills, ...subagents].map((o) => option(o.name, o, o.scope)),
          ...paths.map((path) => option('SKILL.md · ' + path.split('/').at(-2), path, path)),
        ],
        async (choice) => {
          if (typeof choice !== 'string') return ui.view(choice.name, choice.description || choice.name);
          const original = await app.call('read', { path: choice });
          return ui.menu(choice, items({ view: 'Preview', edit: 'Edit in $EDITOR' }), async (action) => {
            if (action === 'view') return ui.view(choice, original);
            const text = await ui.edit(choice, original);
            if (text === original) return;
            await ui.confirm('Write changes?', choice);
            await app.call('skill-save', { path: choice, text, original });
            return ui.notice('Saved · ' + choice);
          });
        },
      );
    }
    case 'instructions': {
      const inventory = await app.call('inventory');
      const files = inventory.instructionFiles;
      return ui.menu(
        'Instruction files',
        files.map((f) => option(f.path, f.path, f.scope)),
        async (path) => {
          const { text } = await app.call('instruction-file', { path });
          const edited = await ui.edit(path, text);
          if (text === edited) return;
          await ui.confirm('Write changes?', path);
          return app.call('instruction-file-save', { path, text: edited });
        },
      );
    }
  }
}
