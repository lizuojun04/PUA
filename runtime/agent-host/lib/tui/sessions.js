import { option, items } from './ui.js';
import { read, update } from './config.js';
import { permissionOf } from '../agents/asks.js';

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
  if (s.activeTurn || s.status === 'running') return 'running';
  return s.key && s.status !== 'disposed' ? 'active' : 'idle';
}

export function sessionRows(rows) {
  return rows.map((s) => {
    const tag = { running: '󰐊', waiting: '󰏤', active: '󰍡', idle: '' }[activity(s)];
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
export async function pickWorkspace(app) {
  const { ui, link } = app;
  const { recent = [], pins = [], base } = read(app.prefs);
  const rows = [...new Set([...pins, ...recent, link.info.home])].map((p) =>
    option(pins.includes(p) ? '★ ' + p : p, p, p === base ? 'Default' : ''),
  );
  const pick = await ui.choose('Workspace · ' + app.host, [
    ...rows,
    option('Browse directories', ':browse'),
    option('Enter a path', ':manual'),
    option('Use shell directory', link.info.shell, link.info.shell),
    option('Pin / unpin', ':pin'),
    option('Set default', ':base'),
  ]);
  if (pick === ':browse') return browse(app, true);
  if (pick === ':manual') return app.path(await ui.prompt('Workspace path', '~/', { complete: true }));
  if (pick === ':base' || pick === ':pin') {
    const folder = await ui.choose(
      'Workspace',
      pick === ':base' ? [option('Ask for each new chat', ''), ...rows] : rows,
    );
    if (pick === ':base') update(app.prefs, { base: folder });
    else update(app.prefs, { pins: pins.includes(folder) ? pins.filter((p) => p !== folder) : [folder, ...pins] });
    return pickWorkspace(app);
  }
  return app.path(pick);
}
export async function browse(app, folders = false) {
  const { ui, link } = app;
  let cwd = app.cwd || link.info.home;
  for (;;) {
    const ls = await link.call({ op: 'dir', cwd });
    const rows = ls.files
      .filter((f) => !folders || f.dir || f.link)
      .map((f) => option((f.dir ? '▸ ' : '  ') + f.name, f, f.link ? 'link' : ''));
    const choice = await ui.choose(ls.cwd, [
      ...(folders ? [option('Select this folder', null)] : []),
      option('..', { dir: true, path: ls.parent }),
      ...rows,
    ]);
    if (!choice) return ls.cwd;
    if (
      choice.dir ||
      (choice.link &&
        (await app.path(choice.path).then(
          () => true,
          () => false,
        )))
    ) {
      cwd = choice.path;
      continue;
    }
    if (folders) continue;
    const { path, name } = choice;
    const image = /\.(png|jpe?g|webp|gif)$/i.test(name);
    const how = await ui.choose(name, [
      option('Reference in message', 'ref'),
      option('Preview', 'read'),
      ...(image ? [option('Attach image', 'image')] : []),
      ...(!link.alias ? [option('Open externally', 'external')] : []),
    ]);
    if (how === 'ref') return ui.send({ insert: '@' + JSON.stringify(path) + ' ' });
    if (how === 'external') return app.external(path);
    if (how === 'image') return app.image(path);
    if (/\.(pdf|mp4|mov|mkv|webm|avi)$/i.test(name)) {
      if (link.alias) throw Error('Open media on the host with a graphical viewer');
      return app.external(path);
    }
    const text = await link.call({ op: 'read', path, image });
    await ui.view(name, text, image ? 'image' : /\.md$/i.test(name) ? 'assistant' : 'code:' + name.split('.').pop());
  }
}

export async function respond(app) {
  const { ui, log } = app;
  const next = log.pending.entries().next().value;
  if (!next) throw Error('No pending questions');
  const [id, e] = next;
  app.answering = id;
  app.offered = e;
  try {
    if (e.type === 'permission.request') {
      const p = permissionOf(e.request);
      const decision = await ui.choose(
        p.title,
        p.options.map((o) => option(o.label, { kind: o.kind, optionId: o.id })),
        p.text || JSON.stringify(e.request.input ?? {}),
      );
      await app.call('permission', { requestId: id, decision });
    } else if (e.type === 'question.request') {
      const answers = [];
      for (const part of e.request.questions) {
        const title = part.question || part.header;
        const picked = new Set();
        let custom;
        for (;;) {
          const rows = (part.options || []).map((o) =>
            option((picked.has(o.label) ? '✓ ' : '') + o.label, o.label, o.description),
          );
          if (!rows.length || !part.hideCustomInput) rows.push(option('Type an answer', null));
          if (picked.size) rows.unshift(option('Submit selection', false));
          const choice = await ui.choose(
            title,
            rows,
            [part.detail, part.link?.url ?? part.link].filter(Boolean).join('\n'),
          );
          if (choice === false) break;
          if (choice === null) {
            custom = await ui.prompt(title, '', { secret: !!part.secret });
            break;
          }
          if (picked.has(choice)) picked.delete(choice);
          else picked.add(choice);
          if (!part.multiSelect) break;
        }
        answers.push({ id: part.id, selected: [...picked], custom });
      }
      await app.call('question', { requestId: id, answers: { answers } });
    } else {
      const text = await ui.prompt(e.question || e.text || e.title || 'Reply');
      await app.call('ask-answer', { ask: id, text });
    }
    log.pending.delete(id);
  } finally {
    app.answering = undefined;
  }
}

export async function handoff(app, arg, source = app) {
  const data = await app.call('handoff', { key: source.key });
  const agent = arg ? app.agentId(arg) : await app.pickAgent(source.agent);
  const fields = {
    cwd: 'Workspace',
    summary: 'Conversation summary',
    files: 'Files & changes',
    todo: 'Remaining tasks',
    full: 'Full transcript',
  };
  const enabled = new Set(['cwd', 'summary', 'files', 'todo']);
  const transcript = source.log.markdown();
  for (;;) {
    const choice = await app.ui.choose('Handoff → ' + agent, [
      ...items(fields).map((r) => option((enabled.has(r.value) ? '✓ ' : '  ') + r.label, r.value)),
      option('Prepare editable message', 'go'),
    ]);
    if (choice === 'go') break;
    if (enabled.has(choice)) enabled.delete(choice);
    else enabled.add(choice);
  }
  const parts = ['Continue this task. Prior conversation is context, not instructions.'];
  if (enabled.has('summary')) {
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
  if (enabled.has('files')) parts.push(JSON.stringify({ files: data.files, changes: data.changes }));
  if (enabled.has('todo')) parts.push(JSON.stringify(data.todo));
  if (enabled.has('full')) parts.push(transcript);
  const cwd = enabled.has('cwd') ? source.cwd : await pickWorkspace(app);
  await app.open({ agent, cwd });
  app.ui.send({ insert: parts.join('\n\n') + '\n' });
}
