import { option } from './ui.js';
import { handoff } from './sessions.js';
import { Transcript } from './transcript.js';

export async function sessionOptions(app, target) {
  const row = app.recent.find((s) => s.backendId === target.agent && s.sessionId === target.session);
  if (!row) throw Error('Session no longer available');
  return app.ui.menu(
    row.title || 'Untitled',
    [
      option('󰏫  Rename', 'rename'),
      option(row.pinned ? '󰐄  Unpin' : '󰐃  Pin', 'pinned'),
      option('  Fork conversation', 'fork'),
      option('󰁯  Move to another agent', 'handoff'),
      ...(row.key && row.status === 'idle' && !row.activeTurn
        ? [option('󰓛  Close idle session', 'release')]
        : []),
      option(row.archived ? '󰀼  Unarchive' : '󰀻  Archive', 'archived'),
      option('󰆴  Delete', 'delete'),
    ],
    (action) => action === 'release'
      ? releaseIdle(app, row)
      : changeSession(app, { ...target, title: row.title, pinned: row.pinned, archived: row.archived }, action),
  );
}

async function releaseIdle(app, { key, instanceId, title, sessionId, backendId }) {
  await app.ui.confirm('Close idle session?', (title || sessionId) + ' · Disconnects all devices. Saved history is kept.');
  await app.call('release-idle', { key, instanceId });
  if (app.link.lastChats?.get(backendId)?.key === key) app.link.lastChats.delete(backendId);
  app.live = app.link.live = app.live.filter(s => s.instanceId !== instanceId);
  app.link.scannedAt = 0;
  if (app.key === key) return app.home();
  app.showRecent();
  await app.refreshRecent();
}

// Borrow one snapshot without redirecting the foreground watch or its draft.
async function sourceOf(app, target) {
  if (app.key && app.key === target.key) return app;
  const key =
    target.key ||
    (
      await app.call('open', {
        backend: target.agent,
        feed: true,
        target: { kind: 'resume', sessionId: target.session, cwd: target.cwd },
      })
    ).key;
  const snapshot = await app.call('attach', { key });
  const log = new Transcript();
  log.apply(snapshot);
  return { agent: target.agent, cwd: snapshot.cwd, key, log };
}

export async function changeSession(app, target, action, value) {
  const { agent: backend, session: sessionId, cwd, title } = target;
  const key = backend + '/' + sessionId;
  if (action === 'handoff') return handoff(app, '', await sourceOf(app, target));
  const request = { action, backend, sessionId, cwd };
  if (action === 'delete') {
    await app.ui.confirm('Delete this conversation permanently?', title || sessionId);
  } else if (action === 'pinned' || action === 'archived') {
    request.value = !target[action];
  } else {
    const initial = action === 'fork' ? 'Fork · ' + (title || backend) : title;
    request.value = value || (await app.ui.prompt('Title', initial));
    if (!request.value) return;
    if (action === 'fork') request.messages = (await sourceOf(app, target)).log.messages();
  }
  const result = await app.call('organize', request);
  if (action === 'fork') return app.open({ session: result.id, agent: backend, cwd });
  const { link } = app;
  if ((result.deleted || result.archived) && link.lastChats?.get(backend)?.key === key) link.lastChats.delete(backend);
  const catalog = (link.catalog ??= []);
  const index = catalog.findIndex((s) => s.backendId === backend && s.sessionId === sessionId);
  if (result.deleted) {
    if (index >= 0) catalog.splice(index, 1);
    app.live = link.live = app.live.filter((s) => s.key !== key);
    if (app.key === key) return app.home();
  } else {
    const saved = { ...catalog[index], backendId: backend, sessionId, cwd, ...result, title: result.title ?? title };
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
