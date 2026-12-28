import { hostLabel } from './link.js';
import { activity, savedSessions, mergeSessions, orderSessions, target } from './sessions.js';

export function refreshCatalog(app, link, backends) {
  const watches = link.catalogWatches ??= new Map();
  const wanted = new Set(backends.filter(b => b.resumable && b.installed !== false &&
    ((link === app.link && b.id === app.agent) || link.browsing?.has(b.id))).map(b => b.id));
  for (const backend of watches.keys()) {
    if (wanted.has(backend)) continue;
    watches.delete(backend);
    link.catalog = link.catalog?.filter(s => s.backendId !== backend);
    if (!link.closed) void link.call({ op: 'catalog-watch', backend, active: false }).catch(() => {});
  }
  for (const backend of wanted) {
    if (watches.has(backend)) continue;
    const watch = { loading: true };
    watches.set(backend, watch);
    const receive = ({ sessions, error }) => {
      if (watches.get(backend) !== watch) return;
      watch.loading = false;
      watch.error = error;
      if (sessions) {
        link.catalog = (link.catalog || [])
          .filter(s => s.backendId !== backend)
          .concat(savedSessions({ sessions, backendId: backend }));
      }
      if (app.link === link) app.showRecent();
      app.ui.active?.onCatalog?.();
    };
    void link.call({ op: 'catalog-watch', backend }, receive).catch(e => receive({ error: e.message }));
  }
}

export function tableRows(rows, agents, host, name) {
  const labels = new Map(agents.map((b) => [b.id, b.label]));
  return rows.map((s) => ({
    agent: labels.get(s.backendId) || s.backendId,
    path: s.cwd || '',
    status: activity(s),
    pinned: !!s.pinned,
    title: s.title?.trim() || 'Untitled',
    host: name ?? (host === undefined ? '' : host || 'Local'),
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
    get live() { return l === app.link ? app.live : l.live || []; },
  }));
  const rows = () =>
    hosts.flatMap(({ link, agents, live }) => {
      const sessions = mergeSessions(live, link.catalog || []).filter((s) => !agent || s.backendId === agent);
      return tableRows(orderSessions(sessions, app.settings.sessionOrder), agents, multi ? link.alias : undefined, multi ? hostLabel(link) : undefined);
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
    if (ui.active?.id !== id) return;
    let loading = pending > 0;
    const problems = [...errors];
    for (const { link, agents } of hosts) {
      for (const [backend, watch] of link.catalogWatches || []) {
        if (agent && agent !== backend) continue;
        if (watch.loading) loading = true;
        if (watch.error) problems.push((agents.find(b => b.id === backend)?.label || backend) + ' · ' + watch.error);
      }
    }
    ui.send({ update: id, loading, sessionRows: rows(), error: problems.join(' · ') });
  };
  ui.active.onCatalog = redraw;
  for (const source of hosts) {
    const { link: l } = source;
    const refresh = async () => {
      const { live, backends } = await l.call({ op: 'list', only: [], mode: 'fast' });
      if (ui.active?.id !== id) return;
      l.live = live;
      source.agents = l.agents = backends;
      if (l === link) {
        app.live = live;
        app.showRecent();
      }
      l.browsing = new Set(backends.filter(b => !agent || b.id === agent).map(b => b.id));
      refreshCatalog(app, l, backends);
    };
    refresh()
      .catch((e) => errors.push(e.message))
      .finally(() => {
        pending--;
        redraw();
      });
  }
  try {
    return await choice;
  } finally {
    for (const { link, agents } of hosts) {
      link.browsing = undefined;
      refreshCatalog(app, link, agents);
    }
  }
}
