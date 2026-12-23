import { activity, savedSessions, mergeSessions, orderSessions, target } from './sessions.js';

// Home and the picker share one in-flight enumeration per host.
function fresh(link) {
  return link.catalog && Date.now() - link.scannedAt < 60000;
}

// Some ACP sessions publish their automatic title only in the backend's
// history. Re-read that agent on a live transition, without probing all CLIs.
export async function refreshTitles(app) {
  const { link, agent } = app;
  if (!app.current?.resumable || link.scanning || link.readingTitles) return;
  const live = app.live.filter((s) => s.backendId === agent && !s.title);
  const signature = JSON.stringify(live.map((s) => [s.key, s.status, s.status === 'idle' ? s.lastActive : undefined]));
  if (!live.length) {
    link.titleSignature = undefined;
    return;
  }
  if (signature === link.titleSignature && Date.now() - link.titlesAt < 60000) return;
  link.readingTitles = true;
  link.titleSignature = signature;
  link.titlesAt = Date.now();
  const before = link.catalog;
  try {
    const { sessions } = await link.call({ op: 'sessions', backend: agent });
    if (before !== link.catalog || link.scanning) return;
    link.catalog = (before || [])
      .filter((s) => s.backendId !== agent)
      .concat(savedSessions({ sessions, backendId: agent }));
    if (app.link === link) {
      app.showRecent();
      app.header();
    }
    app.ui.active?.onCatalog?.();
  } finally {
    link.readingTitles = false;
  }
}

export async function refreshCatalog(app, link, backends) {
  if (fresh(link)) return;
  if (link.scanning) return link.scanning;
  const pending = new Set(backends.filter((b) => b.resumable).map((b) => b.id));
  if (!pending.size) return;
  const initial = Promise.withResolvers();
  link.scanning = initial.promise.finally(() => {
    link.scanning = undefined;
  });
  let received = false;
  link
    .call({ op: 'catalog', backends: [...pending] }, ({ backend, sessions, error }) => {
      pending.delete(backend);
      if (sessions) {
        received = true;
        link.catalog = (link.catalog || [])
          .filter((s) => s.backendId !== backend)
          .concat(savedSessions({ sessions, backendId: backend }));
        if (app.link === link) app.showRecent();
        app.ui.active?.onCatalog?.();
      }
      if (!pending.size && link.scanning) {
        if (received) {
          link.scannedAt = Date.now();
          initial.resolve();
        } else initial.reject(Error(error));
      }
    })
    .catch(initial.reject);
  return link.scanning;
}

export function tableRows(rows, agents, host) {
  const labels = new Map(agents.map((b) => [b.id, b.label]));
  return rows.map((s) => ({
    agent: labels.get(s.backendId) || s.backendId,
    path: s.cwd || '',
    status: activity(s),
    pinned: !!s.pinned,
    title: s.title?.trim() || 'Untitled',
    host: host === undefined ? '' : host || 'Local',
    value: target({ ...s, host }),
  }));
}

export async function pickSession(app, name, arg, previous) {
  const { ui, link } = app;
  const multi = name === 'switch';
  const agent = !multi && arg ? app.agentId(arg) : undefined;
  const links = multi ? [link, ...[...app.links.values()].filter((l) => l !== link && !l.closed)] : [link];
  const hosts = links.map((l) => ({
    link: l,
    agents: l === link ? app.agents : l.agents || [],
    live: l === link ? app.live : l.live || [],
  }));
  const rows = () =>
    hosts.flatMap(({ link, agents, live }) => {
      const sessions = mergeSessions(live, link.catalog || []).filter((s) => !agent || s.backendId === agent);
      return tableRows(orderSessions(sessions, app.settings.sessionOrder), agents, multi ? link.alias : undefined);
    });
  const initial = rows();
  const prev = previous?.value;
  const choice = ui.ask({
    title: multi ? 'Switch session' : 'Resume session',
    sessions: true,
    sessionOptions: !multi,
    loading: true,
    rows: initial,
    value: previous?.filter,
    selected:
      prev &&
      initial.findIndex(
        ({ value }) => value.host === prev.host && value.agent === prev.agent && value.session === prev.session,
      ),
  });
  const { id } = ui.active;
  let pending = hosts.length;
  const errors = [];
  const redraw = () => {
    if (ui.active?.id === id)
      ui.send({ update: id, loading: pending > 0, sessionRows: rows(), error: errors.join(' · ') });
  };
  ui.active.onCatalog = redraw;
  for (const source of hosts) {
    const { link: l } = source;
    const refresh = async () => {
      const { live, backends } = await l.call({ op: 'list', only: [], mode: 'fast' });
      source.live = l.live = live;
      source.agents = l.agents = backends;
      if (l === link) {
        app.live = live;
        app.showRecent();
      }
      if (!fresh(l)) {
        redraw();
        await refreshCatalog(app, l, backends);
      }
    };
    refresh()
      .catch((e) => errors.push(e.message))
      .finally(() => {
        pending--;
        redraw();
      });
  }
  return choice;
}
