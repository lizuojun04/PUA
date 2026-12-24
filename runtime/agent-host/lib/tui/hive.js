import { option } from './ui.js';
import { update } from './config.js';

const layouts = { A: 'Device clusters', B: 'Device hub', D: 'Agent matrix', E: 'Honeycomb' };
const layoutOf = app => app.settings.hiveLayout || 'E';

export async function setHiveLayout(app, name) {
  const choices = Object.keys(layouts);
  if (!Object.hasOwn(layouts, name)) name = choices.find(id => layouts[id].toUpperCase() === name);
  if (!name) throw Error('Press v in Hive to cycle layouts');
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

function overview(app, { devices }) {
  const rows = [], activity = [], groups = [];
  const colors = app.hiveColors ??= new Map();
  for (const [index, { id, name, agents, error }] of devices.entries()) {
    const local = index === 0;
    if (!local && !colors.has(name)) colors.set(name, colors.size + 1);
    const color = local ? 0 : colors.get(name);
    const group = agents.map(({ id: backend, label, state }) => {
      activity.push({ host: id, name, label, state });
      return { id: id + '/' + backend, backend, label, state };
    });
    const detail = error ? 'Unavailable' : group.filter(a => a.state !== 'Ready').length + ' active · ' + group.length + (group.length === 1 ? ' agent' : ' agents');
    rows.push({ ...option(name, id, detail), color, error });
    groups.push({ name, local, color, agents: group, error });
  }
  return { rows, hive: { devices: groups, activity, layout: layoutOf(app) } };
}

export async function hive(app) {
  const { ui } = app;
  let link = await app.connection('');
  let id, retry;
  const update = snapshot => {
    if (!id || ui.active?.id !== id) return;
    if (!snapshot) {
      ui.notice('Reconnecting to local PUA Host…');
      retry = setTimeout(reconnect, 2000);
      return;
    }
    const data = overview(app, snapshot);
    ui.send({ update: id, sessionRows: data.rows, hive: data.hive });
  };
  async function reconnect() {
    try {
      link = await app.connection('');
      if (ui.active?.id === id) update(await link.watchHive(update));
    } catch {
      if (ui.active?.id === id) retry = setTimeout(reconnect, 2000);
    }
  }
  try {
    const { rows, hive } = overview(app, await link.watchHive(update));
    const choice = ui.choose('Hive', rows, '', { hive });
    id = ui.active?.id;
    await choice;
  } finally {
    clearTimeout(retry);
    if (!link.closed) await link.watchHive(null);
  }
}
