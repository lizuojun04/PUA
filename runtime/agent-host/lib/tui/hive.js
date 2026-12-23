import { form, field, check, section, choice, button } from './form.js';
import { changeHiveLink, hiveLinks } from './work.js';
import { basename } from 'node:path';
import { madeType } from '../agents/room-files.js';
import { option, items, cancel } from './ui.js';
import { permissionModes, prepareHiveAccess } from './hive-permissions.js';
import { permissionOption } from './labels.js';
import { update } from './config.js';

const layouts = { A: 'Device clusters', B: 'Room hub', D: 'Agent matrix', E: 'Honeycomb' };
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

async function createRoom(app, { agents, host }) {
  const { ui } = app;
  if (!agents.length) throw Error('No agents available');
  const place = new Map(agents.map(a => [a.host, a.on || a.host]));
  const byId = Object.fromEntries(agents.map(a => [
    a.id, a.on ? (a.label || a.agent) + ' · ' + a.on : a.label || a.id,
  ]));
  const modesById = Object.fromEntries(agents.map(a => [a.id, permissionModes(a.agent || a.id)]));
  const selected = (v) => [v.lead, ...agents.map((a) => a.id).filter((id) => id !== v.lead && v['with:' + id])];
  const remote = (v) => [
    ...new Set(agents.filter((a) => a.host && a.host !== host && selected(v).includes(a.id)).map((a) => a.host)),
  ];
  return form(ui, {
    title: 'New Hive task · ' + app.host,
    save: 'Start task',
    values: {
      lead: agents[0].id, cwd: app.cwd || '~', text: '', workflow: 'delegate',
      ...Object.fromEntries(agents.map(({ id }) => ['mode:' + id, Object.keys(modesById[id])[0]])),
    },
    fields: (v) => [
      field('text', 'Task', 'Describe the task', { multiline: true }),
      field('cwd', 'Workspace', '', { complete: true }),
      choice('lead', 'Lead', byId, true),
      section('Collaborators'),
      ...agents.filter((a) => a.id !== v.lead).map((a) => check('with:' + a.id, byId[a.id], true)),
      ...(selected(v).length > 1 ? [
        choice('workflow', 'Workflow', { delegate: 'Delegate', independent: 'Independent answers' }, true),
        section(v.workflow === 'independent'
          ? 'Everyone answers separately, then the lead summarizes.'
          : 'The lead starts and assigns work as needed.'),
      ] : []),
      ...remote(v).map((host) => field('dir:' + host, 'Folder · ' + place.get(host), 'Same as workspace')),
      section('Permissions · ← / → to choose'),
      ...selected(v).map((id) => choice('mode:' + id, byId[id], modesById[id])),
    ],
    async submit(v) {
      if (!v.text.trim()) throw Error('Enter a task');
      const cwd = await app.path(v.cwd),
        members = selected(v);
      const folders = Object.fromEntries(remote(v).map((h) => [h, v['dir:' + h]?.trim() || cwd]));
      const modes = Object.fromEntries(members.map(id => [id, v['mode:' + id]]));
      const independent = members.length > 1 && v.workflow === 'independent';
      await ui.confirm(
        'Start task · ' + cwd + '?',
        [
          v.text,
          ...(members.length > 1 ? [independent ? 'Independent answers' : 'Delegate'] : []),
          ...members.map(id => byId[id] + ' · ' + modesById[id][modes[id]]),
          ...Object.entries(folders).map(([id, path]) => place.get(id) + ' · ' + path),
        ].join('\n'),
      );
      await prepareHiveAccess(app, host, agents.filter(a => members.includes(a.id)));
      return (
        await app.call('room-open', {
          cwd,
          folders,
          modes,
          each: independent,
          text: v.text,
          agents: members,
          first: [v.lead],
        })
      ).room;
    },
  });
}

function recipient(r, all) {
  return choice('to', 'Recipient', {
    '': all,
    ...Object.fromEntries(r.seats.map((s) => [s.id, (s.name || s.id) + ' · ' + s.node])),
  });
}

function member(ui, room, title, all, visit) {
  const rows = [
    ...(all ? [option(all, null)] : []),
    ...room.seats.map((s) => option(s.name || s.id, s, s.agent + ' · ' + s.node)),
  ];
  return visit ? ui.menu(title, rows, visit) : ui.choose(title, rows);
}

async function board(app, r) {
  const { ui } = app;
  return ui.menu(
    'Task board',
    [
      option('+ Add task', null),
      ...r.tasks.map((t) => option(t.title, t, [t.state, t.who || t.for, t.ask].filter(Boolean).join(' · '))),
    ],
    (task) => taskOptions(app, r, task),
  );
}
async function taskOptions(app, r, task) {
  const { ui } = app;
  const room = r.id;
  if (!task) {
    return form(ui, {
      title: 'Add task',
      values: { title: '', to: '' },
      fields: [field('title', 'Task'), recipient(r, 'Leave open')],
      submit: (v) => app.call('room-add', { room, title: v.title, to: v.to || undefined }),
    });
  }
  const target = { room, task: task.id };
  return ui.menu(
    task.title,
    [
      option('Task details', 'details'),
      ...(task.state !== 'done' ? [option('Assign to member', 'assign')] : []),
      ...(task.state === 'need' ? [option('Answer question', 'answer', task.ask)] : []),
      ...(task.made || []).map((f) => option(f.path, f, f.host)),
    ],
    async (action) => {
      if (action === 'details') return ui.view(task.title, task, 'code:json');
      if (action === 'assign')
        return app.call('room-assign', { ...target, to: (await member(ui, r, 'Assign task')).id });
      if (action === 'answer')
        return app.call('room-answer', { ...target, text: await ui.prompt(task.ask || 'Answer') });
      await showFile(ui, await app.call('room-made', { ...target, path: action.path }));
    },
    task.details || task.ask,
  );
}

async function showFile(ui, file) {
  const bytes = Buffer.from(file.data, 'base64');
  return ui.view(
    file.name,
    bytes.includes(0) ? file.mediaType + ' · ' + file.size + ' bytes' : bytes.toString(),
    'code:txt',
  );
}

async function speak(app, r) {
  const { ui } = app;
  const files = [];
  async function attach(v) {
    const path = v.path.trim();
    if (!path) throw Error('Enter a file path');
    const data = await app.call('read', { path, image: true });
    files.push({ name: basename(path), mediaType: madeType(path), data });
    v.path = '';
  }
  return form(ui, {
    title: 'Send message · ' + app.host,
    save: 'Send',
    values: { to: '', text: '', path: '' },
    fields: () => [
      recipient(r, 'Everyone'),
      field('text', 'Message', '', { multiline: true }),
      field('path', 'File on host', 'Optional', { complete: true }),
      button('add', 'Attach file'),
      ...files.map((f, i) => button('remove:' + i, 'Remove · ' + f.name)),
    ],
    async action(name, v) {
      if (name === 'add') await attach(v);
      else files.splice(Number(name.slice(7)), 1);
      return { focus: 'path' };
    },
    async submit(v) {
      if (!v.text.trim()) throw Error('Enter a message');
      if (v.path.trim()) await attach(v);
      return app.call('room-say', { room: r.id, to: v.to || undefined, text: v.text, files });
    },
  });
}

async function timeline(app, room) {
  const { ui } = app;
  const read = async () => {
    const { messages } = await app.call('room-read', { room, detail: true });
    return messages
      .map((m) => '### ' + m.by + '\n' + m.say + (m.files || []).map((f) => '\n· ' + f.name).join(''))
      .join('\n\n');
  };
  let text = await read();
  const view = ui.view('Hive · Messages', text);
  const { id } = ui.active;
  const update = async () => {
    try {
      const next = await read();
      if (text !== next) ui.send({ update: id, view: { kind: 'assistant', text: next } });
      text = next;
      if (ui.active?.id === id) timer = setTimeout(update, 1500);
    } catch (e) {
      ui.notice(e.message);
    }
  };
  let timer = setTimeout(update, 1500);
  try {
    await view;
  } finally {
    clearTimeout(timer);
  }
}

// A terminal can have several open SSH views. A relay alone does not grant
// permission to delegate work. Match peers by room Host ID, never by hostname.
async function overview(app) {
  const data = await app.call('room-list', { detail: true });
  const ssh = [];
  for (const [alias, link] of app.links) {
    if (!alias || alias.startsWith('@') || link.closed) continue;
    if (app.link.alias && app.link !== link) continue;
    const other = app.link === link ? await app.connection('') : link;
    try {
      other.hiveId ??= (await other.call({ op: 'room-list' })).host;
    } catch (e) {
      if (other.closed) continue;
      throw e;
    }
    const host = other.hiveId;
    if (host === data.host) continue;
    const name = other.alias || other.info.hostname;
    const remote = data.agents.filter(a => a.host === host);
    if (remote.length) {
      for (const a of remote) a.on = name;
    } else {
      ssh.push({ host, alias, name });
    }
  }
  if (ssh.length) {
    const local = await app.connection('');
    const { hosts } = await local.call({ op: 'hosts', action: 'list' });
    for (const peer of ssh) peer.linked = hosts.some(h => h.alias === peer.alias && h.linked);
  }
  return { ...data, ssh };
}

function dashboard(app, { host, agents = [], rooms, ssh }) {
  const devices = new Map([[host, { name: app.host, agents: [] }]]);
  for (const a of agents) {
    const node = a.host || host;
    if (!devices.has(node)) devices.set(node, { name: a.on || node, agents: [] });
    devices.get(node).agents.push({ label: a.label || a.agent || a.id, backend: a.agent || a.id, id: (a.agent || a.id) + '@' + node });
  }
  const activity = [];
  const rows = [option('+ New room', null, rooms.length ? '' : 'No rooms yet')];
  for (const r of rooms) {
    const name = r.title || r.id;
    const state = r.paused ? 'Paused' : r.finished ? 'Done' : '';
    const count = r.members.length;
    const assigned = state => r.tasks.filter(t => t.state === state).flatMap(t => {
      const seat = r.seats?.findIndex(s => s.id === (t.who || t.for));
      return seat >= 0 ? [r.members[seat]] : [];
    });
    rows.push({
      ...option(name, r.id, [state, count + (count === 1 ? ' member' : ' members')].filter(Boolean).join(' · ')),
      members: r.members,
      ...(!state && {
        working: assigned('doing'),
        waiting: assigned('need'),
      }),
    });
    if (state || !r.tasks.length) activity.push({ room: name, state: state || 'Open' });
    else for (const t of r.tasks) {
      const seat = r.seats?.find(s => s.id === (t.who || t.for));
      activity.push({ room: name, state: t.state, by: seat?.name || seat?.label || t.who || t.for, task: t.title });
    }
  }
  for (const { alias, name, host, linked } of ssh) {
    devices.set(host, { name, agents: [], ssh: !linked });
    if (!linked) rows.push(option('Link ' + alias + ' to Hive', ':link:' + alias, 'SSH only'));
  }
  rows.push(option('Manage Hive links', ':links', 'Connect / unlink'));
  return { rows, hive: { devices: [...devices.values()], activity, layout: layoutOf(app) } };
}

export async function hive(app, tasks) {
  const { ui } = app;
  const cursor = {};
  const read = () => overview(app);
  for (;;) {
    let data = await read();
    const { rows, hive } = dashboard(app, data);
    cursor.selected ??= data.rooms.length ? 1 : 0;
    const choice = ui.choose('Hive · ' + app.host, rows, '', { hive, cursor });
    const id = ui.active?.id;
    const refresh = async () => {
      try {
        const next = await read();
        if (ui.active?.id !== id) return;
        data = next;
        const { rows, hive } = dashboard(app, data);
        ui.send({ update: id, sessionRows: rows, hive });
        timer = setTimeout(refresh, 3000);
      } catch (e) {
        if (ui.active?.id === id) ui.notice(e.message);
      }
    };
    let timer = setTimeout(refresh, 3000);
    const selected = await choice.finally(() => clearTimeout(timer));
    try {
      if (selected === ':links') {
        await hiveLinks(app);
        continue;
      }
      if (selected?.startsWith(':link:')) {
        const local = await app.connection('');
        await changeHiveLink(ui, local, { alias: selected.slice(6) });
        cursor.anchor = null;
        continue;
      }
      const room = selected || (await createRoom(app, data));
      if (await roomOptions(app, room, tasks) !== 'deleted') return;
      Object.assign(cursor, {anchor: undefined, selected: 0, value: ''});
    } catch (e) {
      if (e !== cancel) throw e;
    }
  }
}
async function roomOptions(app, room, tasks) {
  const { ui } = app;
  const cursor = {};
  for (;;) {
    const data = await app.call('room-list', { detail: true });
    const r = data.rooms.find((item) => item.id === room);
    if (!r) throw Error('Room no longer available');
    if (tasks) {
      await board(app, r);
      tasks = false;
      continue;
    }
    const action = await ui.choose(
      r.title || room,
      items({
        read: 'Live messages',
        say: 'Send message or file',
        board: 'Task board',
        seats: 'Members & permissions',
        files: 'Attachments',
        stop: 'Stop room',
        rename: 'Rename room',
        delete: 'Delete room',
      }),
      r.tasks.map((t) => t.state + ' · ' + t.title).join('\n'),
      { cursor, grid: r.members },
    );
    try {
      if (action === 'board') await board(app, r);
      if (action === 'read') await timeline(app, room);
      if (action === 'say') await speak(app, r);
      if (action === 'files') {
        const { messages } = await app.call('room-read', { room, detail: true });
        await ui.menu(
          'Attachments',
          messages.flatMap((m) => (m.files || []).map((f) => option(f.name, f.id, m.by))),
          async (file) => showFile(ui, await app.call('room-file', { room, file })),
        );
      }
      if (action === 'seats') {
        const selected = await member(ui, r, 'Members', null, (seat) =>
          ui.menu(
            seat.id,
            [
              ...(seat.key ? [option('Open session & approvals', 'open')] : []),
              option('Change permissions', 'mode', seat.mode),
            ],
            async (op) => {
              if (op === 'open') return seat.key;
              const caps = seat.key && (await app.call('capabilities', { key: seat.key }));
              async function apply(mode) {
                await ui.confirm('Apply ' + mode + ' to ' + seat.id + '?');
                await app.call('room-seat-mode', { room, seat: seat.id, mode });
              }
              const choices = caps?.modes?.options?.length
                ? caps.modes.options.map(({ id, label, description }) => {
                    const [name, hint] = permissionOption(id, label, description);
                    return option(name, id, hint);
                  })
                : items(permissionModes(seat.agent));
              const active = caps?.modes?.current || seat.mode || choices[0].value;
              for (const row of choices) row.label = (row.value === active ? '✓ ' : '  ') + row.label;
              return ui.menu('Permissions', choices, mode => mode === active ? undefined : apply(mode));
            },
          ),
        );
        if (selected) return app.open({ key: selected });
      }
      if (action === 'rename') {
        const title = await ui.prompt('Rename room', r.title || '');
        if (title && title !== r.title) await app.call('room-rename', { room, title });
        continue;
      }
      if (action === 'delete') {
        await ui.confirm('Delete room?', (r.title || room) + '\nThis stops the room and removes its messages, tasks and attachments across devices.');
        await app.call('room-delete', { room });
        return 'deleted';
      }
      if (action === 'stop') {
        await ui.confirm('Stop room ' + room + '?');
        return app.call('room-stop', { room });
      }
    } catch (e) {
      if (e === cancel) continue;
      if (e.code !== 'unknown-op' || !['rename', 'delete'].includes(action)) throw e;
      await ui.view('Host update required', [
        'The running Host on ' + app.host + ' cannot ' + action + ' rooms. No changes were made.',
        'Update both Hosts. Once all tasks have finished, close connected clients and run `pua server stop && pua server start` on each device. Then reconnect Hive.',
      ].join('\n\n')).catch(error => { if (error !== cancel) throw error; });
    }
  }
}
