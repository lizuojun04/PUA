import { form, field, check, toggle, section, choice, button } from './form.js';
import { basename } from 'node:path';
import { madeType } from '../agents/room-files.js';
import { option, items, cancel } from './ui.js';

async function createRoom(app, { agents, host }) {
  const { ui } = app;
  if (!agents.length) throw Error('No agents available');
  const byId = Object.fromEntries(
    agents.map((a) => [a.id, a.label && a.label !== a.id ? a.label + ' · ' + a.id : a.id]),
  );
  const selected = (v) => [v.lead, ...agents.map((a) => a.id).filter((id) => id !== v.lead && v['with:' + id])];
  const remote = (v) => [
    ...new Set(agents.filter((a) => a.host && a.host !== host && selected(v).includes(a.id)).map((a) => a.host)),
  ];
  return form(ui, {
    title: 'New Hive task · ' + app.host,
    save: 'Start task',
    values: { lead: agents[0].id, cwd: app.cwd || '~', text: '' },
    fields: (v) => [
      field('text', 'Task', 'Describe the task', { multiline: true }),
      field('cwd', 'Workspace', '', { complete: true }),
      choice('lead', 'Lead', byId, true),
      section('Collaborators'),
      ...agents.filter((a) => a.id !== v.lead).map((a) => check('with:' + a.id, byId[a.id], true)),
      ...(selected(v).length > 1 ? [toggle('each', 'Independent answers · otherwise lead delegates')] : []),
      ...remote(v).map((host) => field('dir:' + host, 'Folder · ' + host, 'Same as workspace')),
      section('Permission mode IDs'),
      ...selected(v).map((id) => field('mode:' + id, id, 'Default')),
    ],
    async submit(v) {
      if (!v.text.trim()) throw Error('Enter a task');
      const cwd = await app.path(v.cwd),
        members = selected(v);
      const folders = Object.fromEntries(remote(v).map((h) => [h, v['dir:' + h]?.trim() || cwd]));
      const modes = Object.fromEntries(
        members.filter((id) => v['mode:' + id]?.trim()).map((id) => [id, v['mode:' + id].trim()]),
      );
      await ui.confirm(
        'Start task · ' + cwd + '?',
        [v.text, ...members, ...Object.entries(folders).map(([id, path]) => id + ' · ' + path)].join('\n'),
      );
      return (
        await app.call('room-open', {
          cwd,
          folders,
          modes,
          each: members.length > 1 && !!v.each,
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

export async function hive(app, tasks) {
  const { ui } = app;
  const data = await app.call('room-list', { detail: true });
  return ui.menu(
    'Hive · ' + app.host,
    [
      option('+ New task', null),
      ...data.rooms.map((r) =>
        option(
          r.title || r.id,
          r.id,
          [r.paused ? 'Paused' : r.finished ? 'Done' : '', r.members.length + ' members'].filter(Boolean).join(' · '),
        ),
      ),
    ],
    async (id) => {
      const room = id || (await createRoom(app, data));
      return roomOptions(app, room, tasks);
    },
  );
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
              if (caps?.modes?.options?.length)
                return ui.menu(
                  'Permissions',
                  caps.modes.options.map((o) => option(o.label || o.id, o.id, o.description)),
                  apply,
                );
              return apply(await ui.prompt('Permission mode ID', seat.mode || ''));
            },
          ),
        );
        if (selected) return app.open({ key: selected });
      }
      if (action === 'stop') {
        await ui.confirm('Stop room ' + room + '?');
        return app.call('room-stop', { room });
      }
    } catch (e) {
      if (e !== cancel) throw e;
    }
  }
}
