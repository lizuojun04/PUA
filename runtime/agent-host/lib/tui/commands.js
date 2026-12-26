import { notificationSettings } from './notifications.js';
import { officialAgy, showUsage } from './usage.js';
import { defaultKeys, help } from './help.js';
import { english, effortLabel, permissionOption, nativeCommandHint } from './labels.js';
import { hostNetwork } from './network.js';
import { applyChannelEffort } from './dsh-effort.js';
import { form, field } from './form.js';
import { sessionTool, sessionTools } from './session-tools.js';
import { changeSession, sessionOptions } from './session-options.js';
import { pickSession } from './catalog.js';
import { previewImage } from './images.js';
import { copyReply } from './clipboard.js';
import { grouped, cancel, option, items } from './ui.js';
import { update, openPane, saveLayout, restore, pane } from './config.js';
import { history, sessionRows, pickWorkspace, browse, handoff, respond } from './sessions.js';
import { trajectory } from './navigation.js';
import { agents, channels, mcp, login, launchArgs } from './manage.js';
import { hive, setHiveLayout } from './hive.js';
import { hosts, profiles } from './work.js';

const imageDateTime = new Intl.DateTimeFormat('sv-SE', { dateStyle: 'short', timeStyle: 'short', hourCycle: 'h23' });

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
  usage: 'Limits, context and cost',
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
  images: 'Attach or preview images',
  diff: 'Inspect changes',
  tools: 'Expand or collapse tools, thinking and completed todos',
  host: 'Switch host',
  hosts: 'Manage hosts and devices',
  hive: 'Agent status across devices',
  ...sessionTools,
  release: 'Close live sessions',
  open: 'Open window or split',
  layout: 'Save tmux layout',
  restore: 'Restore layout',
  titles: 'tmux window titles',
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
      grouped(
        items({ startup: '  Startup', theme: '  Colors', keys: '  Key bindings', mouse: '󰍽  Mouse capture' }),
        items({ network: '  Host network', notifications: '󰂚  Notifications' }),
      ),
      (selected) => preference(app, selected),
    );
  }
  if (key === 'network') return hostNetwork(app);
  if (key === 'notifications') return notificationSettings(app);
  if (key === 'startup') {
    const id = await ui.choose('Start in', grouped(
      [option('New chat', null)],
      app.agents.filter((b) => b.installed).map((b) => option(b.label, b.id)),
    ));
    await app.call('preferences', { changes: { defaultAgent: id } });
    update(app.prefs, { auto: !!id });
    return;
  }
  if (key === 'theme')
    patch.theme = await ui.choose('Colors', items({ terminal: 'Terminal', night: 'Tokyo Night', plain: 'Monochrome' }));
  if (key === 'keys') {
    const keys = [...'abcdefghijklmnopqrstuvwxyz'].filter((c) => c !== 'n' && c !== 'p').map((c) => 'ctrl+' + c);
    patch.keys = await form(ui, {
      title: 'Key bindings · enter command names without /',
      values: { ...(settings.keys || defaultKeys) },
      fields: keys.map((combo) => field(combo, combo, defaultKeys[combo] || 'Unassigned')),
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
    patch[key] = await ui.choose(key === 'titles' ? commands.titles : 'Mouse capture', [option('Enabled', true), option('Disabled', false)]);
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
      if (app.foreground) {
        await ui.confirm('Open this DSH session?', 'Changing channel effort may reload the selected session.');
        await app.foreground.open(app.target);
        return tune(app.foreground, name, arg);
      }
      const all = await app.call('channels');
      const channel = all.channels.find((c) => c.id === app.current.activeChannel.id);
      if (!all.dshEffortLevels) throw Error('Update PUA Host to configure DSH thinking effort');
      if (!channel) throw Error('Channel no longer available');
      const model = caps.models?.options.find((o) => o.id === caps.models.current)?.label || app.modelName;
      const levels = channel.dshEfforts?.[model];
      if (levels?.length) return applyChannelEffort(app, channel.id, levels, arg);
      throw Error('No effort levels declared for ' + (model || 'this model') + '. Configure supported levels in Channels → Advanced settings.');
    }
    throw Error((app.current?.label || 'Agent') + ' does not expose thinking effort for this session');
  }
  const rows = (options || []).map((o) => {
    const id = o.id ?? o.model ?? o;
    if (kind === 'mode') {
      const [label, detail] = permissionOption(id, o.label, o.description);
      return option(label, id, detail);
    }
    return option(english(o.label) || english(o.name) || id, id, english(o.description));
  });
  if (!arg) {
    const current = kind === 'effort' ? caps.effort.current ?? '' : caps[kind + 's']?.current;
    const effort = kind === 'model' && (caps.effort?.levels?.length || (app.agent === 'acp:dsh' && app.current?.activeChannel));
    const choices = effort ? grouped([option('Thinking effort', null, caps.effort?.current)], rows) : rows;
    const selected = choices.findIndex(row => row.value !== null && row.value === current);
    for (const row of choices) {
      if (kind === 'effort') {
        row.label = (row.value === current ? ' ' : ' ') + effortLabel(row.value, row.label);
        row.detail = '';
      }
      if (kind !== 'effort' && selected >= 0) row.label = (row.value === current ? '✓ ' : '  ') + row.label;
    }
    let detail = '';
    if (selected < 0 && kind === 'mode') detail = 'Current mode: ' + (current ? permissionOption(current)[0] : 'Not reported');
    if (selected < 0 && kind === 'model') {
      detail = 'Current model: ' + (current || app.modelName || 'Not reported');
      if (!choices.length) return ui.view('Model', detail + '\n\nNo models available to select.');
    }
    return ui.menu(name, choices, apply, detail, { selected: Math.max(0, selected) });
  }
  return apply(arg);
  async function apply(choice) {
    if (choice === null) return tune(app, 'effort');
    await app.call(kind, { [kind]: choice });
    app.caps = await app.call('capabilities');
    if (kind === 'model') app.log.model = app.caps.models?.current || choice;
    if (kind === 'effort' || kind === 'model') app.log.metrics.effort = app.caps.effort?.current;
  }
}
export function nativeName(command) {
  const name = command.replace(/^\//, '');
  return Object.hasOwn(commands, name) ? 'agent:' + name : name;
}

export async function command(app, name, arg) {
  const { ui, log } = app;
  if (!Object.hasOwn(commands, name)) return false;
  switch (name) {
    case 'native': {
      if (!app.key) await app.open({ agent: app.agent || (await app.pickAgent()), cwd: app.cwd });
      const { commands: catalog } = await app.call('commands');
      app.caps.commands = catalog;
      app.header();
      const commands = catalog.filter(c => !c.name.startsWith('$'));
      if (!commands.length) return ui.notice('No native commands reported by this agent.');
      const row = await ui.choose(
        'Agent commands',
        commands.map((c) => option(c.name, c, nativeCommandHint(c))),
      );
      ui.send({ insert: '/' + nativeName(row.name) + ' ' });
      return;
    }
    case 'usage':
      if (!app.key && !officialAgy(app)) throw Error('Open a session first');
      return showUsage(app);
    case 'copy':
      return copyReply(app);
    case 'exit':
      return ui.send({ quit: true });
    case 'sessions':
    case 'details':
      return ui.send({ panel: name });
    case 'help':
      return ui.ask({ title: 'Commands and shortcuts', view: { kind: 'shortcuts', tables: help(commands, app.settings.keys) } });
    case 'settings':
    case 'theme':
    case 'titles':
    case 'keys':
      return preference(app, name);
    case 'new':
      return app.newChat(arg ? app.agentId(arg) : app.agent);
    case 'agent':
      return app.switchAgent(arg ? app.agentId(arg) : await app.pickAgent());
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
      if (app.key) app.newChat(app.agent, app.cwd);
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
    case 'host':
    case 'hosts':
      return hosts(app, name === 'hosts', arg);
    case 'hive':
      if (name === 'hive' && arg) await setHiveLayout(app, arg.trim().toUpperCase());
      return hive(app);
    case 'files':
      return browse(app);
    case 'images': {
      const images = app.images.get(app.id) || [];
      const restored = new Set(images.map(img => img.source));
      const gallery = [...images, ...[...log.pictures.values()].reverse().filter(img => !restored.has(img.id))];
      return ui.menu(
        'Attachments',
        grouped(
          [option('Paste from clipboard', -1), option('Image path', -2)],
          gallery.map(img => {
            const time = img.time ?? log.pictures.get(img.source)?.time;
            return option('Preview · ' + (img.name || img.id), img, time > 0 ? imageDateTime.format(time) : '');
          }),
          images.map((img, i) => option('Remove ' + img.name, i)),
        ),
        async (i) => {
          if (typeof i === 'object') return previewImage(app, gallery, i);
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
  if (name === 'release' || Object.hasOwn(sessionTools, name)) return sessionTool(app, name, arg);
  switch (name) {
    case 'answer':
      return respond(app);
    case 'queue':
      return ui.view('Queued messages', log.queued.map((r) => r.text).join('\n\n'));
    case 'stop':
      return app.stop();
    case 'compact':
      return app.call('compact');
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
        grouped(
          skills.map(o => option(o.name, o, o.scope)),
          subagents.map(o => option(o.name, o, o.scope)),
          paths.map(path => option('SKILL.md · ' + path.split('/').at(-2), path, path)),
        ),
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
