import { basename } from 'node:path';
import { madeType } from '../agents/room-files.js';
import { option, items, cancel } from './ui.js';
import { pickWorkspace } from './sessions.js';

async function createRoom(app, { agents, host }) {
  const { ui } = app;
  const choices = agents.map((a) => option(a.label || a.id, a, a.id));
  const lead = await ui.choose('Lead for this task', choices);
  const selected = new Set([lead]);
  for (;;) {
    const row = await ui.choose('Collaborators', [
      option('Continue', null),
      ...choices
        .filter((o) => o.value !== lead)
        .map((o) => option((selected.has(o.value) ? '✓ ' : '') + o.label, o.value, o.detail)),
    ]);
    if (!row) break;
    if (selected.has(row)) selected.delete(row);
    else selected.add(row);
  }
  const cwd = app.cwd || (await pickWorkspace(app));
  const folders = {},
    modes = {};
  const members = [...selected].map((a) => a.id);
  for (const a of selected) {
    if (a.host && a.host !== host && !Object.hasOwn(folders, a.host))
      folders[a.host] = await ui.prompt('Working directory · ' + a.host, cwd);
  }
  let each = false;
  for (;;) {
    const action = await ui.choose('Task setup', [
      option('Write task', 'start', cwd),
      ...(members.length > 1
        ? [option('How to collaborate', 'each', each ? 'Independent answers' : 'Lead delegates')]
        : []),
      ...members.map((id) => option('Permissions · ' + id, id, modes[id] || 'Default')),
    ]);
    if (action === 'start') break;
    if (action === 'each') each = !each;
    else {
      const mode = await ui.prompt('Permission mode ID · blank for default', modes[action] || '');
      if (mode) modes[action] = mode;
      else delete modes[action];
    }
  }
  const text = await ui.prompt('Task for ' + lead.id);
  await ui.confirm(
    'Start task · ' + cwd + '?',
    [text, ...members, ...Object.entries(folders).map(([id, path]) => id + ' · ' + path)].join('\n'),
  );
  return (await app.call('room-open', { cwd, folders, modes, each, text, agents: members, first: [lead.id] })).room;
}

function member(ui, room, title, all) {
  return ui.choose(title, [
    ...(all ? [option(all, null)] : []),
    ...room.seats.map((s) => option(s.name || s.id, s, s.agent + ' · ' + s.node)),
  ]);
}

async function board(app, r) {
  const { ui } = app;
  const room = r.id;
  const task = await ui.choose('Task board', [
    option('+ Add task', null),
    ...r.tasks.map((t) => option(t.title, t, [t.state, t.who || t.for, t.ask].filter(Boolean).join(' · '))),
  ]);
  if (!task) {
    const title = await ui.prompt('Task');
    const seat = await member(ui, r, 'Assign task', 'Leave open');
    return app.call('room-add', { room, title, to: seat?.id });
  }
  const target = { room, task: task.id };
  const action = await ui.choose(
    task.title,
    [
      option('Task details', 'details'),
      ...(task.state !== 'done' ? [option('Assign to member', 'assign')] : []),
      ...(task.state === 'need' ? [option('Answer question', 'answer', task.ask)] : []),
      ...(task.made || []).map((f) => option(f.path, f, f.host)),
    ],
    task.details || task.ask,
  );
  if (action === 'details') return ui.view(task.title, task, 'code:json');
  if (action === 'assign') return app.call('room-assign', { ...target, to: (await member(ui, r, 'Assign task')).id });
  if (action === 'answer') return app.call('room-answer', { ...target, text: await ui.prompt(task.ask || 'Answer') });
  await showFile(ui, await app.call('room-made', { ...target, path: action.path }));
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
  const seat = await member(ui, r, 'Message to', 'Everyone');
  const text = await ui.prompt('Message');
  const files = [];
  while (
    await ui.choose(
      'Message · ' + (seat?.id || 'Everyone'),
      [option('Send', false), option('+ Attach file', true)],
      [text, ...files.map((f) => f.name)].join('\n'),
    )
  ) {
    const path = await ui.prompt('Path on ' + app.host, (app.cwd || '~') + '/', { complete: true });
    files.push({
      name: basename(path),
      mediaType: madeType(path),
      data: await app.call('read', { path, image: true }),
    });
  }
  await app.call('room-say', { room: r.id, to: seat?.id, text, files });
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
  const overview = () => app.call('room-list', { detail: true });
  let data = await overview();
  const room =
    (await ui.choose('Hive · ' + app.host, [
      option('+ New task', null),
      ...data.rooms.map((r) =>
        option(
          r.title || r.id,
          r.id,
          [r.paused ? 'Paused' : r.finished ? 'Done' : '', ...r.members].filter(Boolean).join(' · '),
        ),
      ),
    ])) || (await createRoom(app, data));
  for (;;) {
    data = await overview();
    const r = data.rooms.find((item) => item.id === room);
    if (!r) throw Error('Room no longer available');
    const action = tasks
      ? 'board'
      : await ui.choose(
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
        );
    tasks = false;
    try {
      if (action === 'board') await board(app, r);
      if (action === 'read') await timeline(app, room);
      if (action === 'say') await speak(app, r);
      if (action === 'files') {
        const { messages } = await app.call('room-read', { room, detail: true });
        const file = await ui.choose(
          'Attachments',
          messages.flatMap((m) => (m.files || []).map((f) => option(f.name, f.id, m.by))),
        );
        await showFile(ui, await app.call('room-file', { room, file }));
      }
      if (action === 'seats') {
        const seat = await member(ui, r, 'Members');
        const op = await ui.choose(seat.id, [
          ...(seat.key ? [option('Open session & approvals', 'open')] : []),
          option('Change permissions', 'mode', seat.mode),
        ]);
        if (op === 'open') return app.open({ key: seat.key });
        const caps = seat.key && (await app.call('capabilities', { key: seat.key }));
        const mode = caps?.modes?.options?.length
          ? await ui.choose(
              'Permissions',
              caps.modes.options.map((o) => option(o.label || o.id, o.id, o.description)),
            )
          : await ui.prompt('Permission mode ID', seat.mode || '');
        await ui.confirm('Apply ' + mode + ' to ' + seat.id + '?');
        await app.call('room-seat-mode', { room, seat: seat.id, mode });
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
