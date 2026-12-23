import { option } from './ui.js';
import { update } from './config.js';

const layouts = { A: 'Device clusters', B: 'Device hub', D: 'Agent matrix', E: 'Honeycomb' };
const layoutOf = app => app.settings.hiveLayout || 'E';

export async function setHiveLayout(app, name) {
  const current = layoutOf(app);
  const choices = Object.keys(layouts);
  if (name === undefined) {
    name = await app.ui.choose('Hive layout', choices.map(id =>
      option((current === id ? '✓ ' : '  ') + layouts[id], id)),
      '', { selected: choices.indexOf(current) });
  }
  if (!Object.hasOwn(layouts, name)) name = choices.find(id => layouts[id].toUpperCase() === name);
  if (!name) throw Error('Choose a Hive layout in /settings');
  update('settings', { hiveLayout: name });
  app.settings.hiveLayout = name;
}

export async function cycleHiveLayout(app, menu) {
  if (app.ui.active?.id !== menu) return;
  const choices = Object.keys(layouts);
  const next = choices[(choices.indexOf(layoutOf(app)) + 1) % choices.length];
  await setHiveLayout(app, next);
  app.ui.send({ update: menu, hiveLayout: next });
}

async function overview(app) {
  const links = [...new Set([app.link, ...app.links.values()])];
  const results = await Promise.all(links.map(async link => {
    const local = !link.alias;
    const name = local ? link.info.hostname : link.alias;
    try {
      const { devices: [here, ...peers] } = await link.call({ op: 'hive-status' });
      return { here: { ...here, name, local }, peers };
    } catch (error) {
      let reason = error.message;
      if (link.closed) reason = 'Disconnected. Use /host to reconnect.';
      if (error.code === 'unknown-op') reason = 'Update PUA Host and reconnect.';
      return { here: { id: 'unavailable:' + name, name, local, error: reason, agents: [], sessions: [] }, peers: [] };
    }
  }));
  const hosts = new Map();
  for (const { here } of results) hosts.set(here.id, here);
  for (const peer of results[0].peers) if (!hosts.has(peer.id)) hosts.set(peer.id, peer);
  const rows = [], activity = [], groups = [];
  for (const { id, name, local, agents, sessions, error } of hosts.values()) {
    const group = agents.map(({ id: backend, label }) => {
      const live = sessions.filter(s => s.agent === backend);
      const state = live.some(s => s.waiting) ? 'Waiting' : live.some(s => s.busy) ? 'Working' : 'Ready';
      activity.push({ host: id, name, label, state });
      return { id: id + '/' + backend, backend, label, state };
    });
    const detail = error ? 'Unavailable' : group.filter(a => a.state !== 'Ready').length + ' active · ' + group.length + (group.length === 1 ? ' agent' : ' agents');
    rows.push({ ...option(name, id, detail), error });
    groups.push({ name, local, agents: group, error });
  }
  return { rows, hive: { devices: groups, activity, layout: layoutOf(app) } };
}

export async function hive(app) {
  const { ui } = app;
  const { rows, hive } = await overview(app);
  const choice = ui.choose('Hive', rows, '', { hive });
  const id = ui.active?.id;
  const refresh = async () => {
    try {
      const data = await overview(app);
      if (ui.active?.id === id) ui.send({ update: id, sessionRows: data.rows, hive: data.hive });
    } catch (error) {
      if (ui.active?.id === id) ui.notice(error.message);
    }
    if (ui.active?.id === id) timer = setTimeout(refresh, 3000);
  };
  let timer = setTimeout(refresh, 3000);
  await choice.finally(() => clearTimeout(timer));
}
