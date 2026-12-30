import { copyText } from './clipboard.js';
import { grouped, items, option } from './ui.js';
import { offered, sessionTools } from './session-tools.js';
import { handoff, target as sessionTarget } from './sessions.js';

const more = grouped(items({
  status: 'Session details',
  usage: 'Usage & limits',
  trajectory: 'Trajectory',
}), items({
  search: 'Search this conversation',
  queue: 'Pending inputs',
  compact: 'Compact context',
  copy: 'Copy last reply',
  export: 'Export Markdown',
}), items({
  skills: 'Skills & subagents',
  instructions: 'Instruction files',
  diff: 'Inspect changes',
}), items(sessionTools));

export async function sessionOptions(app, target) {
  const row = app.recent.find((s) => s.backendId === target.agent && s.sessionId === target.session);
  if (!row || (target.host !== undefined && target.host !== app.link.alias)) throw Error('Session no longer available');
  const actions = row.actions ?? [];
  const selected = { ...sessionTarget(row), title: row.title, pinned: row.pinned, archived: row.archived,
    actions, renameInCli: row.renameInCli };
  const visible = name => !app.key || app.key !== selected.key || offered(app, name);

  const title = row.title || 'Untitled';
  const configure = (action) => sessionAction(app, selected, action);
  return app.ui.menu(
    title,
    grouped([
      ...(visible('model') ? [option('󰚩  Model & effort', 'model')] : []),
      ...(visible('permissions') ? [option('󰒃  ' + (app.caps?.configuration?.find(c => c.primary && c.category === 'mode')?.label ??
        (app.caps?.modeCommand && app.caps.modeCommand !== 'mode' ? 'Permission mode' : 'Session mode')), 'permissions')] : []),
      option('󰋽  More', 'more', '›'),
    ], [
      ...(actions.includes('rename') ? [option('󰏫  Rename', 'rename')]
        : row.renameInCli ? [option('󰏫  Rename in CLI', 'rename-cli', row.renameInCli.command)] : []),
      option(row.pinned ? '󰐄  Unpin' : '󰐃  Pin', 'pinned'),
      ...(actions.includes('fork') ? [option('  Fork conversation', 'fork')] : []),
      option('󰁯  Move to another agent', 'handoff'),
      ...(row.key && row.status === 'idle' && !row.activeTurn
        ? [option('󰓛  Close idle session', 'release')]
        : []),
      ...(actions.includes('archived') ? [option(row.archived ? '󰀼  Unarchive' : '󰀻  Archive', 'archived')] : []),
      ...(actions.includes('delete') ? [option('󰆴  Delete', 'delete')] : []),
    ]),
    (action) => {
      if (action === 'more') return app.ui.menu('More · ' + title, more.filter(item => visible(item.value)), configure);
      if (action === 'model' || action === 'permissions') return configure(action);
      if (action === 'rename-cli') return renameInCli(app, row);
      if (action === 'release') return releaseIdle(app, row);
      return changeSession(app, selected, action);
    },
  );
}

async function renameInCli(app, row) {
  const { resume, command } = row.renameInCli;
  const detail = [
    'Close the idle session in PUA before reopening it on ' + app.host + '.',
    resume,
    'In the interactive CLI, enter ' + command + ' <new title>. Reopen in PUA to refresh.',
  ].join('\n');
  const choice = await app.ui.choose('Rename in CLI', [
    option('Copy resume command', 'resume'),
    option('Prepare rename command', 'rename'),
  ], detail);
  const text = choice === 'resume' ? resume : command + ' ' + (await app.ui.prompt('New title', row.title)).trim();
  if (text.includes('\n') || text.includes('\r')) throw Error('Expected a single line');
  app.ui.finish();
  app.ui.notice(await copyText(app.ui, text, choice + ' command'));
}

async function sessionAction(app, target, action) {
  if ((action === 'native' || action === 'upload') && (!app.key || app.key !== target.key)) {
    await app.ui.confirm('Open the selected session?', (target.title || target.session) + ' · This action uses its prompt. Your current draft will be kept.');
    await app.open(target);
    return app.command(action);
  }
  const selected = await sourceOf(app, target, action);
  if (action === 'search') {
    const query = (await app.ui.prompt('Search this conversation')).trim().toLowerCase();
    if (!query) return;
    return app.ui.view('Search · ' + (target.title || target.session), selected.log.markdown(query) || 'No matches');
  }
  return selected.command(action);
}

async function releaseIdle(app, { key, instanceId, title, sessionId, backendId }) {
  await app.ui.confirm('Close idle session?', (title || sessionId) + ' · Disconnects all devices. Saved history is kept.');
  await app.call('release-idle', { key, instanceId });
  if (app.link.lastChats?.get(backendId)?.key === key) app.link.lastChats.delete(backendId);
  app.live = app.link.live = app.live.filter(s => s.instanceId !== instanceId);
  if (app.key === key) return app.home();
  app.showRecent();
  await app.refreshRecent();
}

async function sourceOf(app, target, action) {
  if (app.key && app.key === target.key) return app;
  if (!target.key) {
    await app.ui.confirm('Load this session in the background?', target.title || target.session);
    const { key } = await app.call('open', {
      backend: target.agent,
      feed: true,
      target: { kind: 'resume', sessionId: target.session, cwd: target.cwd },
    });
    target.key = key;
  }
  const readLog = action !== 'model' && action !== 'permissions';
  const snapshot = readLog ? await app.call('attach', { key: target.key }) : undefined;
  return app.sessionView(target, snapshot);
}

export async function changeSession(app, target, action, value, through) {
  const { agent: backend, session: sessionId, cwd, title } = target;
  const key = backend + '/' + sessionId;
  if (action === 'handoff') return handoff(app, '', await sourceOf(app, target, action));
  const request = { action, backend, sessionId };
  if (action === 'delete') {
    await app.ui.confirm('Delete this conversation?', title || sessionId);
    app.ui.finish();
    app.ui.busy('Deleting conversation…');
  } else if (action === 'pinned' || action === 'archived') {
    request.value = !target[action];
  } else {
    const initial = action === 'fork' ? 'Fork · ' + (title || backend) : title;
    request.value = value || (await app.ui.prompt('Title', initial));
    if (!request.value) return;
    if (action === 'fork') {
      app.ui.finish();
      app.ui.busy('Forking session…');
      if (through !== undefined) request.through = through;
    }
  }
  const result = await app.call('organize', request);
  if (action === 'fork') return app.open({ session: result.id, agent: backend, cwd: result.cwd ?? cwd });
  const { link } = app;
  if ((result.deleted || result.archived) && link.lastChats?.get(backend)?.key === key) link.lastChats.delete(backend);
  const catalog = (link.catalog ??= []);
  const index = catalog.findIndex((s) => s.backendId === backend && s.sessionId === sessionId);
  if (result.deleted) {
    app.ui.send({ forgetMedia: [JSON.stringify([link.alias, key, backend])] });
    if (index >= 0) catalog.splice(index, 1);
    app.live = link.live = app.live.filter((s) => s.key !== key);
    if (app.key === key) return app.home();
  } else {
    const saved = { actions: target.actions, renameInCli: target.renameInCli, ...catalog[index],
      backendId: backend, sessionId, cwd, ...result, title: result.title ?? title };
    if (index >= 0) catalog[index] = saved;
    else catalog.push(saved);
    if (action === 'rename') {
      const live = app.live.find((s) => s.key === key);
      if (live) live.title = result.title;
      if (app.key === key) app.log.title = result.title;
    }
  }
  if (!catalog.some((s) => s.backendId === backend && s.archived)) app.archived = false;
  app.showRecent();
}
