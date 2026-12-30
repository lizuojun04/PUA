import { imageLimits } from '../agent-host/lib/agents/image-input.js';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { SessionActivity } from '../agent-host/lib/agents/session-activity.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';
import { trajectory } from '../agent-host/lib/tui/navigation.js';
import { mediaChanges } from '../agent-host/lib/tui/images.js';
import { App } from '../agent-host/lib/tui/app.js';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { claudeBackend, codexBackend } from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';

test('settling requests reveals the still-running tool, then the subagent, until interrupted', () => {
  const activity = new SessionActivity();
  activity.apply({ type: 'turn.start' });
  activity.apply({ type: 'subagent.start', agentId: 'child', parentCallId: 'spawn' });
  activity.apply({ type: 'tool.call', callId: 'a', name: 'shell' });
  activity.apply({ type: 'permission.request', request: { requestId: 'perm' } });
  activity.apply({ type: 'question.request', request: { requestId: 'ask' } });
  assert.equal(activity.current.kind, 'approval');
  activity.apply({ type: 'permission.settled', requestId: 'perm' });
  assert.equal(activity.current.kind, 'question');
  activity.apply({ type: 'question.settled', requestId: 'ask' });
  assert.equal(activity.current.callId, 'a');
  activity.apply({ type: 'tool.result', callId: 'a' });
  assert.equal(activity.current.kind, 'subagent');
  activity.apply({ type: 'turn.end', reason: { kind: 'interrupted' } });
  assert.equal(activity.current, undefined);
});

test('compaction is visible and a successful standalone compact is a valid turn', () => {
  const log = new Transcript();
  log.apply({ events: [{ type: 'turn.start' }, { type: 'compaction.start' }] });
  assert.equal(log.activity, 'Compacting context');
  log.apply({
    events: [
      { type: 'compaction.end', ok: true },
      { type: 'turn.end', reason: { kind: 'completed' } },
    ],
  });
  assert.equal(log.failed, false);
  assert.equal(log.activity, undefined);
  assert.ok(log.rows.some((r) => r.text === 'Context compacted'));
  log.apply({ events: [{ type: 'turn.start' }, { type: 'turn.end' }] });
  assert.equal(log.failed, true);
  const failure = new Transcript();
  failure.apply({
    events: [
      { type: 'turn.start' },
      { type: 'compaction.start' },
      { type: 'compaction.end', ok: false, error: 'Unavailable' },
      { type: 'turn.end' },
    ],
  });
  assert.equal(failure.failed, true);
  assert.deepEqual(
    failure.rows.map((r) => r.text),
    ['Compaction failed · Unavailable'],
  );
});

test('TUI keeps tool progress, plans, hook outcomes, worker lanes and relays separate', () => {
  const log = new Transcript();
  log.apply({
    events: [
      { type: 'todo.write', items: [{ content: 'Check', status: 'in_progress' }] },
      { type: 'todo.write', items: [{ content: 'Check', status: 'completed' }] },
      { type: 'notice', key: 'hook:1', level: 'info', text: 'Hook started', hook: {} },
      { type: 'notice', key: 'hook:1', level: 'info', text: 'Hook blocked', hook: { status: 'blocked' } },
      { type: 'subagent.start', agentId: 'worker', parentCallId: 'spawn' },
      { type: 'tool.call', parentCallId: 'spawn', name: 'read', callId: 'same' },
      { type: 'tool.call', name: 'write', callId: 'same' },
      { type: 'tool.progress', callId: 'same', elapsedMs: 3210, message: 'halfway' },
      { type: 'agent.message', message: { messageId: 'm', to: 'worker', text: 'Check this', state: 'issued' } },
      { type: 'agent.message', message: { messageId: 'm', state: 'delivered' } },
    ],
  });
  assert.equal(log.lanes.get('spawn').rows[0].name, 'read');
  assert.equal(log.rows.filter((r) => r.kind === 'plan').length, 1);
  assert.deepEqual(
    log.rows[0].items,
    [{ content: 'Check', status: 'completed' }],
  );
  assert.deepEqual(
    log.rows.slice(1).map((r) => r.text),
    ['Hook blocked', 'write', 'Agent → worker · Check this · delivered'],
  );
  assert.equal(log.rows[1].kind, 'warning');
  assert.equal(log.rows[2].progress, '3s · halfway');
});

test('tool images update their call in place in both live and replayed transcripts', () => {
  const a = { id: 'a', name: '14.png' }, b = { id: 'b', name: '06.png' };
  const events = [
    { type: 'tool.call', callId: 'first', name: 'read' },
    { type: 'tool.call', callId: 'second', name: 'other' },
    { type: 'tool.output', callId: 'second', text: 'partial output' },
    { type: 'tool.result', callId: 'second', isError: true, images: [a, b, a], imageTime: 123 },
    { type: 'tool.result', callId: 'first', text: 'ok', images: [a], imageTime: 123 },
    { type: 'assistant.message', text: 'done' },
  ];
  const log = new Transcript();
  for (const event of events) log.apply({ events: [event] });
  const replay = new Transcript();
  replay.apply({ events });
  assert.deepEqual(replay.rows, log.rows);
  assert.deepEqual(log.rows.map(r => r.kind), ['tool', 'tool', 'assistant']);
  assert.deepEqual(log.rows.map(r => r.body), ['ok', 'partial output', undefined]);
  assert.deepEqual(log.rows[0].imageRefs, ['a']);
  assert.deepEqual(log.rows[1].imageRefs, ['a', 'b']);
  assert.equal(log.rows[1].failed, true);
  assert.equal(log.pictures.size, 2);
  assert.equal(log.pictures.get('a').time, 123);
  assert.match(trajectory(log), /Image · 14.png · \/images to preview[\s\S]*Images · 14.png, 06.png · \/images to preview/);
  assert.deepEqual(log.apply({ events: [events[4]] }), [[0, log.rows[0]]]);
});

test('standalone and subagent images keep their own preview entry points', () => {
  const log = new Transcript();
  log.apply({ events: [
    { type: 'assistant.message', images: [{ id: 'reply' }] },
    { type: 'tool.result', callId: 'outside-window', images: [{ id: 'older' }] },
    { type: 'tool.call', callId: 'tool', name: 'read', parentCallId: 'worker' },
    { type: 'tool.result', callId: 'tool', parentCallId: 'worker', images: [{ id: 'worker-img' }] },
  ] });
  assert.deepEqual(log.rows.map(r => r.text), ['Image · reply · /images to preview', 'Image · older · /images to preview']);
  assert.deepEqual(log.lanes.get('worker').rows[0].imageRefs, ['worker-img']);
  assert.deepEqual([...log.pictures.keys()], ['reply', 'older', 'worker-img']);
});

test('result images in /images use the session scoped host reference', async () => {
  const app = new App(() => {});
  app.key = 'codex/thread';
  app.log.apply({ events: [
    { type: 'tool.call', callId: 'draw', name: 'draw' },
    { type: 'tool.result', callId: 'draw', images: [{ id: 'pic', name: 'preview.png' }] },
  ] });
  app.link = {
    call: async (m) => {
      assert.deepEqual(m, { op: 'result-image', key: 'codex/thread', imageId: 'pic' });
      return 'bytes';
    },
  };
  let shown;
  app.ui.menu = (_, rows, choose) => choose(rows.find((row) => row.value.id === 'pic').value);
  app.ui.view = async (title, load, kind, gallery, asset) => {
    assert.deepEqual(asset, { draft: app.id, id: 'pic' });
    assert.equal(gallery, false);
    shown = [title, await load(), kind];
  };
  await app.command('images');
  assert.deepEqual(shown, ['preview.png', 'bytes', 'image']);
});

test('/images navigates between drafts and results and fetches only the selected result', async () => {
  const app = new App(() => {});
  app.key = 'codex/thread';
  const draft = { id: 1, name: 'draft.png', base64: 'draft' };
  app.log.apply({ events: [{ type: 'tool.result', callId: 'draw', images: [{ id: 'pic', name: 'result.png' }] }] });
  const views = [];
  app.link = {
    call: async (m) => {
      assert.equal(views.length, 1);
      assert.deepEqual(m, { op: 'result-image', key: 'codex/thread', imageId: 'pic' });
      return 'bytes';
    },
  };
  app.images.set(app.id, [draft]);
  app.ui.menu = (_, rows, choose) => choose(rows.find((row) => row.label === 'Preview · draft.png').value);
  app.ui.view = async (title, load, kind, gallery) => {
    views.push([title, await load(), kind, gallery]);
    return [-1, 1][views.length - 1];
  };
  await app.command('images');
  assert.deepEqual(views, [
    ['1/2 · draft.png', 'draft', 'image', true],
    ['2/2 · result.png', 'bytes', 'image', true],
    ['1/2 · draft.png', 'draft', 'image', true],
  ]);
  assert.deepEqual(app.images.get(app.id), [draft]);
});

test('Codex does not report model stalls during compaction or concurrent tools and resumes the watchdog', async (t) => {
  let client;
  const cwd = process.cwd();
  const hub = {
    async call(method) {
      if (method === 'thread/resume')
        return { model: 'mock', thread: { id: 'thread', turns: [] }, initialTurnsPage: { data: [], nextCursor: null } };
      return {};
    },
    attach(_, sink) {
      client = sink;
      return () => {};
    },
    onGlobalRequest() {},
    onGlobal() {
      return () => {};
    },
  };
  const session = await codexBackend.open(
    { kind: 'resume', sessionId: 'thread', cwd },
    { cwd, locale: () => 'en', debug() {}, sharedCodex: async () => ({ hub, release() {} }) },
    { executable: { path: 'codex', version: '0.180.0' }, env: { HOME: cwd } },
  );
  const events = [];
  session.subscribe((batch) => events.push(...batch));
  const feed = (method, args) => client.notification(method, { threadId: 'thread', turnId: 't', ...args });
  const stalled = () => events.filter((e) => e.key === 'codex-model-stalled').length;
  const compact = { type: 'contextCompaction', id: 'cc' };
  const sleep = { type: 'sleep', id: 's', durationMs: 180000 };
  const view = { type: 'imageView', id: 'view', path: '/fixture.png' };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  try {
    feed('turn/started', { turn: { id: 't', status: 'inProgress', items: [] } });
    feed('item/started', { item: compact });
    t.mock.timers.tick(180000);
    assert.equal(stalled(), 0);
    feed('item/completed', { item: compact });
    feed('thread/compacted', {});
    assert.deepEqual(
      events.filter((e) => e.type.startsWith('compaction.')).map((e) => e.type),
      ['compaction.start', 'compaction.end'],
    );
    feed('item/started', { item: { ...compact, id: 'next' } });
    feed('thread/compacted', {});
    feed('item/completed', { item: { ...compact, id: 'next' } });
    assert.equal(events.filter((e) => e.type === 'compaction.end').length, 2);
    feed('item/started', { item: sleep });
    feed('item/started', { item: view });
    feed('item/completed', { item: view });
    t.mock.timers.tick(180000);
    assert.equal(stalled(), 0);
    feed('item/completed', { item: sleep });
    t.mock.timers.tick(120001);
    assert.equal(stalled(), 1);
    feed('turn/completed', { turn: { id: 't', status: 'completed', items: [] } });
  } finally {
    t.mock.timers.reset();
    await session.dispose();
  }
});

test('history reuses the harness reference and submits the recalled attachment with its original mark', async () => {
  const frames = [], calls = [];
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  const app = new App(frame => frames.push(frame));
  app.caps = { images:imageLimits() };
  app.key = 'codex/thread';
  app.link = { alias: 'qh01', call: async m => {
    calls.push(m);
    if (m.op === 'result-image') return png;
    return { accepted: true };
  }};
  app.log.apply({ events: [{ type: 'user.message', text: '中文', images: [{ id: 'file', name: 'first.png' }], imageMarks: [[3, 4]] }] });
  const row = app.log.rows[0];
  assert.deepEqual(row.imageRefs, ['file']);
  const request = { action: 'historyImage', draft: app.id, imageId: row.imageRefs[0] };
  await Promise.all([app.input(request), app.input({ ...request, attachment: -1, number: 4 })]);
  assert.deepEqual(calls, [{ op: 'result-image', key: app.key, imageId: 'file' }]);
  assert.equal(frames[0].historyImage.base64, png);
  assert.equal(frames[1].historyImage.attachment, -1);
  app.addImage('second.png', Buffer.from(png, 'base64'));
  assert.equal(frames.at(-1).attachImage.number, 5);
  await app.send('中文!', false, [-1], [3]);
  assert.deepEqual(calls.at(-1).input.images, [{ name: 'first.png', mediaType: 'image/png', base64: png, mark: [3, 4] }]);
  assert.equal(row.text, '中文');
  assert.equal(app.images.get(app.id).length, 1);
});

test('discarded, missing and cross-session image references cannot silently submit a partial prompt', async () => {
  const frames = [];
  const app = new App(frame => frames.push(frame));
  app.key = 'acp:agy/session';
  let finish;
  app.link = { alias: 'remote', call: () => new Promise(resolve => { finish = resolve; }) };
  app.log.apply({ events: [{ type: 'user.message', text: 'pic', images: [{ id: 'original' }] }] });
  const request = { action: 'historyImage', draft: app.id, imageId: 'original', attachment: -1, number: 1 };
  assert.deepEqual(app.log.rows[0].imageMarks, [[3, 1]]);
  await app.input({ ...request, draft: 'other' });
  assert.equal(app.images.size, 0);
  const loading = app.input(request);
  await assert.rejects(app.send('pic', false, [-1], [3]), /Wait for the images/);
  app.removeImages(app.id, [-1]);
  finish('ignored');
  await loading;
  assert.deepEqual(frames, []);
  app.link.call = async () => { throw Error('expired'); };
  await app.input(request);
  await assert.rejects(app.send('pic', false, [-1], [3]), /unavailable/);
  assert.equal(frames[0].historyImage.base64, undefined);
  app.removeImages(app.id, [-1]);
  app.link.call = async () => 'broken';
  await app.input(request);
  await assert.rejects(app.send('pic', false, [-1], [3]), /unavailable/);
});

test('remote paste requests clipboard data from the renderer for both images and text', async t => {
  const saved = process.env.SSH_TTY;
  t.after(() => {
    if (saved === undefined) delete process.env.SSH_TTY;
    else process.env.SSH_TTY = saved;
  });
  process.env.SSH_TTY = '/dev/pts/test';
  const frames = [];
  const app = new App(frame => frames.push(frame));
  app.link = { alias: 'remote' };
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  const paste = app.clipboard();
  assert.deepEqual(frames[0], { pasting: true });
  assert.equal(frames[1].menu.clipboard, true);
  app.ui.answer({ id: frames[1].menu.id, base64: png, extension: 'png' });
  await paste;
  assert.equal(frames.at(-2).attachImage.base64, png);
  assert.deepEqual(frames.at(-1), { pasting: false });
  const text = app.clipboard();
  app.ui.answer({ id: frames.at(-1).menu.id, text: 'notes', typed: 'after' });
  await text;
  assert.deepEqual(frames.slice(-3), [{ insert: 'notes' }, { insert: 'after' }, { pasting: false }]);
  const denied = app.clipboard();
  app.ui.answer({ id: frames.at(-1).menu.id, error: 'Kitty denied clipboard access.' });
  await assert.rejects(denied, /denied/);
  assert.deepEqual(frames.at(-1), { pasting: false });
});

test('clipboard paste closes the gallery and clears its animation on a local read failure', async () => {
  const frames = [];
  const app = new App(frame => frames.push(frame));
  app.ui.visible = 5;
  app.readClipboard = async () => { throw Error('Clipboard unavailable'); };
  await assert.rejects(app.clipboard(), /unavailable/);
  assert.deepEqual(frames, [{ dismiss: 5 }, { pasting: true }, { pasting: false }]);
  app.working = true;
  await app.input({ action: 'paste' });
  assert.deepEqual(frames.at(-2), { pasting: false });
});

test('/images shows local dates and minutes on the right for inputs, restored drafts, tools and subagents only', async () => {
  const app = new App(() => {});
  app.key = 'codex/thread';
  app.link = { alias: 'local' };
  const imageTime = new Date(2026, 4, 8, 15, 7, 55).getTime();
  app.log.apply({ events: [
    { type: 'user.message', id: 'u', images: [{ id: 'a' }, { id: 'b' }], imageTime },
    { type: 'assistant.message', images: [{ id: 'reply' }], imageTime: new Date(2026, 4, 9, 0, 3).getTime() },
    { type: 'tool.result', callId: 'view', images: [{ id: 'view' }], imageTime },
    { type: 'tool.result', parentCallId: 'child', callId: 'v', images: [{ id: 'sub' }], imageTime },
    { type: 'user.message', id: 'unknown', images: [{ id: 'unknown' }], time: Date.now() },
  ] });
  app.images.set(app.id, [{ id: 1, name: 'draft' }, { id: 2, name: 'restored', source: 'a' }]);
  app.ui.menu = (_, rows) => {
    const previews = rows.filter(r => r.label.startsWith('Preview'));
    assert.deepEqual(previews.map(r => [r.value.id, r.detail]), [
      [1, ''], [2, '2026-05-08 15:07'], ['unknown', ''], ['sub', '2026-05-08 15:07'],
      ['view', '2026-05-08 15:07'], ['reply', '2026-05-09 00:03'], ['b', '2026-05-08 15:07'],
    ]);
  };
  await app.command('images');
});

test('Codex image dates use real turn start, never the replay or receipt clock', async t => {
  let client;
  const item = id => ({ id, type: 'userMessage', content: [{ type: 'localImage', path: 'demo.png' }] });
  const turn = (id, startedAt) => ({ id, startedAt, status: 'completed', items: [item(id)] });
  const turns = [turn('a', 1700000000), turn('b')];
  const hub = {
    async call(method) {
      if (method === 'thread/resume') return {
        thread: { id: 'thread', turns }, initialTurnsPage: { data: turns.slice().reverse(), nextCursor: null },
      };
      return {};
    },
    attach(_, sink) { client = sink; return () => {}; },
    onGlobalRequest() {},
    onGlobal() { return () => {}; },
  };
  const cwd = process.cwd();
  const session = await codexBackend.open(
    { kind: 'resume', sessionId: 'thread', cwd },
    { cwd, locale: () => 'en', debug() {}, sharedCodex: async () => ({ hub, release() {} }) },
    { executable: { path: 'codex', version: '0.180.0' }, env: { HOME: cwd } },
  );
  t.after(() => session.dispose());
  const history = (await session.history()).filter(e => e.images);
  assert.equal(history.find(e => e.anchor === 'a').imageTime, 1700000000000);
  assert.equal(history.find(e => e.anchor === 'b').imageTime, undefined);
  const events = [];
  session.subscribe(batch => events.push(...batch));
  for (const [id, startedAt] of [['c', 1800000000], ['d', undefined]]) {
    const feed = (method, data) => client.notification(method, { threadId: 'thread', turnId: id, ...data });
    feed('turn/started', { turn: { id, startedAt, status: 'inProgress', items: [] } });
    feed('item/started', { item: item(id) });
    const view = { type: 'imageView', id: 'view-' + id, path: '/fixture.png' };
    feed('item/started', { item: view });
    feed('item/completed', { item: view });
    feed('turn/completed', { turn: turn(id, startedAt) });
  }
  assert.deepEqual(events.filter(e => e.images).map(e => e.imageTime), [1800000000000, 1800000000000, undefined, undefined]);
});

test('Claude prompt images use the message timestamp without inheriting an earlier date', async t => {
  const home = await mkdtemp(join(tmpdir(), 'pua-claude-preview-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const project = join(home, 'projects', 'demo');
  await mkdir(project, { recursive: true });
  const message = (uuid, parentUuid, timestamp) => ({
    type: 'user', uuid, parentUuid, timestamp,
    message: { role: 'user', content: [
      { type: 'text', text: 'Describe this' },
      { type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'YQ==' } },
    ] },
  });
  const stamp = '2026-05-11T11:00:00.000Z';
  const entries = [message('first', null, stamp), message('second', 'first')];
  await writeFile(join(project, 'thread.jsonl'), entries.map(e => JSON.stringify(e)).join('\n') + '\n');
  const previous = process.env.CLAUDE_CONFIG_DIR;
  process.env.CLAUDE_CONFIG_DIR = home;
  t.after(() => {
    if (previous === undefined) delete process.env.CLAUDE_CONFIG_DIR;
    else process.env.CLAUDE_CONFIG_DIR = previous;
  });
  const { events } = await claudeBackend.catalog.preview('thread');
  assert.deepEqual(events.filter(e => e.images).map(e => e.imageTime), [Date.parse(stamp), undefined]);
});

test('gallery cache hits navigate without fetching the original from the host', async () => {
  const requests = [];
  const steps = ['load', 1, -1];
  const app = new App(({ menu }) => {
    requests.push(menu.view);
    app.ui.answer({ id: menu.id, step: steps.shift() });
  });
  let reads = 0;
  const asset = { draft: 'a', id: 'pic' };
  const open = () => app.ui.view('Picture', async () => { reads++; return 'data'; }, 'image', true, asset);
  assert.equal(await open(), 1);
  assert.equal(await open(), -1);
  assert.equal(reads, 1);
  assert.deepEqual(requests.map(view => view.text), [undefined, 'data', undefined]);
  assert.ok(requests.every(view => view.asset === asset));
});

test('only confirmed edits and reused image ids invalidate cached media', () => {
  const frames = [];
  const app = { id: 'A', log: { pictures: new Map([['old', {}]]) }, ui: { send: f => frames.push(f) } };
  mediaChanges(app, [{ type: 'user.message', images: [{ id: 'new' }] },
    { type: 'tool.result', isError: true, structured: { diffs: [{ path: 'wrong' }] } }]);
  assert.equal(frames.length, 0);
  mediaChanges(app, [{ type: 'tool.result', images: [{ id: 'old' }],
    presentation: { diffs: [{ path: 'a', movePath: 'b' }], card: 'files', files: [{ path: 'a' }, { path: 'c' }] } }]);
  assert.deepEqual(frames, [{ mediaChanges: { draft: 'A', paths: ['a', 'b', 'c'], images: ['old'] } }]);
});

test('session reset replaces the TUI projection and accepts new info in the same frame', () => {
  const log = new Transcript();
  log.apply({ events: [
    { type: 'session.ready', model: 'base' },
    { type: 'user.message', source: 'user', text: 'old' },
    { type: 'pending.changed', items: [{ text: 'queued' }] },
    { type: 'todo.write', items: [{ content: 'stale', status: 'pending' }] },
    { type: 'subagent.start', agentId: 'agent' },
    { type: 'question.request', request: { requestId: 'old' } },
  ] });
  const previous = log.rows;
  log.apply({ events: [
    { type: 'notice', level: 'info', text: 'before' },
    { type: 'session.reset' },
    { type: 'notice', level: 'info', text: 'local command output', key: 'output' },
    { type: 'notice', level: 'info', text: 'final output', key: 'output' },
    { type: 'notice', level: 'notice', text: 'new' },
  ] });
  assert.notEqual(previous, log.rows);
  assert.deepEqual(log.rows.map(r => r.text), ['final output','new']);
  assert.equal(log.pending.size + log.workers.size + log.queued.length, 0);
  assert.equal(log.firstPrompt, undefined);
  assert.equal(log.plan, undefined);
  assert.equal(log.model, 'base');
});

test('a child permission stays actionable after the parent turn and settles by request ID', () => {
  const log = new Transcript();
  log.apply({events:[
    {type:'permission.request',parentCallId:'child',request:{requestId:'pending'}},
    {type:'question.request',request:{requestId:'root'}},
    {type:'turn.end',turn:1},
  ]});
  assert.deepEqual([...log.pending.keys()],['pending']);
  log.apply({events:[{type:'permission.settled',requestId:'pending'}]});
  assert.equal(log.pending.size,0);
});
