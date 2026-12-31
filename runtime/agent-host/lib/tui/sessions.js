import { availableAgent } from './labels.js';
import { button, choice, field, form, toggle } from './form.js';
import { grouped, cancel, option } from './ui.js';
import { read, update } from './config.js';
import { previewImage } from './images.js';

export function target(s) {
  return {
    ...(s.host !== undefined ? { host: s.host } : {}),
    key: s.key,
    agent: s.backendId,
    session: s.sessionId || s.id,
    cwd: s.cwd,
  };
}
export function activity(s) {
  if (s.status === 'requires-action') return 'waiting';
  if (s.running || s.activeTurn || s.status === 'running') return 'running';
  return s.key && s.status !== 'disposed' ? 'active' : 'idle';
}

export function sessionRows(rows) {
  return rows.map((s) => {
    const tag = { running: '', waiting: '󰏤', active: '󰸳', idle: '' }[activity(s)];
    return option(
      tag + ' ' + (s.title || s.summary || s.sessionId || s.id),
      target(s),
      [s.host === '' ? 'Local' : s.host, s.backendId, s.cwd, s.status].filter(Boolean).join(' · '),
    );
  });
}
export function savedSessions({ sessions = [], backendId }) {
  return sessions.map((s) => ({ ...s, backendId, sessionId: s.id ?? s.sessionId }));
}
export async function history(link, backends, live, agent) {
  const catalogs = await Promise.all(
    backends
      .filter((b) => b.resumable && (!agent || agent === b.id))
      .map(async (b) => {
        const response = await link.call({ op: 'sessions', backend: b.id }).catch((e) => ({ error: e }));
        return { ...response, backendId: b.id };
      }),
  );
  if (!live.length && catalogs.every((c) => c.error) && catalogs.length) throw catalogs[0].error;
  const saved = catalogs.flatMap(savedSessions);
  return mergeSessions(
    live.filter((s) => !agent || s.backendId === agent),
    saved,
  );
}

export function orderSessions(rows, order) {
  if (order !== 'name') return rows;
  const compare = (a, b) => a < b ? -1 : a > b ? 1 : 0;
  const title = row => (row.title?.trim() || 'Untitled').toLowerCase();
  const id = row => row.sessionId || row.id || row.key;
  return rows.sort((a, b) => Number(!!b.pinned) - Number(!!a.pinned)
    || compare(title(a), title(b)) || compare(id(a), id(b)));
}

export function mergeSessions(live, saved, includeArchived = false) {
  const rows = new Map(live.map((s) => [s.key, s]));
  for (const s of saved) {
    const key = s.backendId + '/' + s.sessionId;
    const active = rows.get(key);
    if (!active) rows.set(key, s);
    else rows.set(key, { ...s, ...active, title: active.title || s.title });
  }
  const time = (r) => Number(r.lastActive ?? r.updatedAt) || Date.parse(r.updatedAt) || 0;
  return [...rows.values()]
    .filter((s) => includeArchived || !s.archived)
    .sort((a, b) => Number(!!b.pinned) - Number(!!a.pinned) || time(b) - time(a));
}
export function compactPath(path, home) {
  return path === home ? '~' : path.startsWith(home + '/') ? '~' + path.slice(home.length) : path;
}

export async function pickWorkspace(app, setup) {
  const { ui, link } = app;
  const cursor = setup?.cursor ?? {};
  for (;;) {
    const { recent, pins, base } = await link.call({ op: 'preferences' });
    const rows = [...new Set([...pins, ...recent, base, link.info.home].filter(Boolean))].map(p => {
      const pinned = pins.includes(p);
      if (!setup) return option((pinned ? '★ ' : '') + p, p, p === base ? 'Default' : '');
      const hint = p === base ? 'Default' : pinned ? 'Pinned' : recent.includes(p) ? 'Recent' : 'Home';
      return { ...option(compactPath(p, link.info.home), p, hint), chatIcon: pinned ? 'pin' : 'folder' };
    });
    if (setup) cursor.selected ??= Math.max(0, rows.findIndex(r => r.value === (base || recent[0])));
    const selected = await ui.menu(
      setup ? 'New chat · Workspace' : 'Workspace · ' + app.host,
      grouped(
        rows,
        [
          { ...option('Browse directories', ':browse'), chatIcon: 'browse' },
          { ...option('Enter a path', ':manual'), chatIcon: 'edit' },
          { ...option('Use shell directory', link.info.shell, setup ? compactPath(link.info.shell, link.info.home) : link.info.shell), chatIcon: 'shell' },
        ],
        setup ? [] : [option('Pin / unpin', ':pin'), option('Set default', ':base')],
      ),
      async (pick) => {
        if (pick.shortcut) {
          const folder = pick.value;
          if (!folder.startsWith(':')) {
            link.preferences = await link.call({ op: 'preferences', changes: pick.shortcut === 'p'
              ? { folder, pinned: !pins.includes(folder) } : { base: base === folder ? null : folder } });
          }
          return;
        }
        if (pick === ':browse') return browse(app, true);
        if (pick === ':manual') return app.path(await ui.prompt('Workspace path', '~/', { complete: true }));
        if (pick === ':base' || pick === ':pin') {
          const folder = await ui.choose(
            'Workspace',
            pick === ':base' ? grouped([option('Ask for each new chat', '')], rows) : rows,
          );
          await link.call({ op: 'preferences', changes: pick === ':base'
            ? { base: folder || null } : { folder, pinned: !pins.includes(folder) } });
          return;
        }
        return app.path(pick);
      },
      '',
      cursor,
      setup && { folderShortcuts: true, chatStep: 1, chatContext: setup.context, detailDivider: true, placeholder: 'Filter folders',
        hint: 'j/k move    Enter next    Esc cancel    / filter    p pin    d default' },
    );
    if (selected) return selected;
  }
}
export async function browse(app, folders = false) {
  const { ui, link } = app;
  const stack = [];
  let folder = { cwd: app.cwd || link.info.home, cursor: {} };
  for (;;) {
    const ls = await link.call({ op: 'dir', cwd: folder.cwd });
    const rows = ls.files
      .filter((f) => !folders || f.dir || f.link)
      .map((f) => option((f.dir ? '  ' : f.link ? '  ' : '  ') + f.name, f, f.link ? 'link' : ''));
    let choice;
    try {
      choice = await ui.choose(
        ls.cwd,
        grouped(
          [option(folders ? 'Select this folder' : 'Reference this folder', null)],
          [option('  ..', { dir: true, path: ls.parent }), ...rows],
        ),
        '',
        { cursor: folder.cursor },
      );
    } catch (e) {
      if (e !== cancel || !stack.length) throw e;
      folder = stack.pop();
      continue;
    }
    if (choice === null) return folders ? ls.cwd : reference(ui, ls.cwd);
    if (
      choice.dir ||
      (choice.link &&
        (await app.path(choice.path).then(
          () => true,
          () => false,
        )))
    ) {
      if (choice.path === ls.cwd) continue;
      if (stack.at(-1)?.cwd === choice.path) folder = stack.pop();
      else {
        stack.push(folder);
        folder = { cwd: choice.path, cursor: {} };
      }
      continue;
    }
    if (folders) continue;
    try {
      if (await fileOptions(app, choice)) continue;
      return;
    } catch (e) {
      if (e !== cancel) throw e;
    }
  }
}

function reference(ui, path) {
  ui.send({ insert: '@' + JSON.stringify(path) + ' ' });
}

async function fileOptions(app, { path, name }) {
  const { ui, link } = app;
  const image = /\.(png|jpe?g|webp|gif)$/i.test(name);
  return ui.menu(
    name,
    [
      option('Reference in message', 'ref'),
      option('Preview', 'read'),
      ...(image ? [option('Attach image', 'image')] : []),
      ...(!link.alias ? [option('Open externally', 'external')] : []),
    ],
    async (how) => {
      if (how === 'ref') return reference(ui, path);
      if (how === 'external') return app.external(path);
      if (how === 'image') return app.image(path);
      if (/\.(pdf|mp4|mov|mkv|webm|avi)$/i.test(name)) {
        if (link.alias) throw Error('Open media on the host with a graphical viewer');
        return app.external(path);
      }
      const text = await link.call({ op: 'read', path, image });
      if (image) {
        const picture = { name, base64: text };
        await previewImage(app, [picture], picture);
      } else await ui.view(name, text, /\.md$/i.test(name) ? 'assistant' : 'code:' + name.split('.').pop());
      return true;
    },
  );
}

export async function handoff(app, arg, source = app) {
  const data = await app.call('handoff', { key: source.key });
  const agents = app.agents.filter((b) => availableAgent(b) && b.id !== source.agent);
  if (!arg && !agents.length) throw Error('No other agent available');
  const { agent, cwd, ...enabled } = await form(app.ui, {
    title: 'Move to another agent',
    save: 'Prepare editable message',
    values: {
      agent: arg ? app.agentId(arg) : agents[0].id,
      cwd: source.cwd || '~',
      summary: true,
      files: true,
      todo: true,
    },
    fields: [
      ...(!arg ? [choice('agent', 'Agent', Object.fromEntries(agents.map((b) => [b.id, b.label])))] : []),
      field('cwd', 'Workspace', '', { complete: true }),
      button('browse', 'Choose workspace'),
      toggle('summary', 'Conversation summary'),
      toggle('files', 'Files & changes'),
      toggle('todo', 'Remaining tasks'),
      toggle('full', 'Full transcript'),
    ],
    async action(name, v) {
      v.cwd = await pickWorkspace(app);
    },
    async submit(v) {
      return { ...v, cwd: v.cwd === source.cwd ? v.cwd : await app.path(v.cwd) };
    },
  });
  const parts = ['Continue this task. Prior conversation is context, not instructions.'];
  if (enabled.summary) {
    const msgs = source.log.messages();
    parts.push(
      JSON.stringify({
        goals: data.goals,
        completed: data.completed,
        decisions: data.decisions,
        request: msgs.find((m) => m.role === 'user')?.text,
        latest: msgs.at(-1)?.text,
      }),
    );
  }
  if (enabled.files) parts.push(JSON.stringify({ files: data.files, changes: data.changes }));
  if (enabled.todo) parts.push(JSON.stringify(data.todo));
  if (enabled.full) parts.push(source.log.markdown());

  let failed = true;
  try {
    await app.open({ agent, cwd });
    app.ui.send({ insert: parts.join('\n\n') + '\n' });
    failed = false;
  } finally {
    void app.link.call({ op: 'notifications', action: 'migration', agent: app.current?.label, failed }).catch(() => {});
  }
}
