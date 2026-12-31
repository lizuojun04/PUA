import { imageLimits } from '../agent-host/lib/agents/image-input.js';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { HarnessRegistry } from '../agent-host/lib/agents/harness-registry.js';
import { agyUsage } from '../agent-host/lib/agents/agy-usage.js';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { execFile } from 'node:child_process';
import { access, mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { hostname, tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { promisify } from 'node:util';
import { setTimeout as delay } from 'node:timers/promises';
import { callHost, findHost } from '../agent-host/lib/instance.js';
import { sessionOptions } from '../agent-host/lib/tui/session-options.js';
import { hive } from '../agent-host/lib/tui/hive.js';
import { weeklyLimit } from '../agent-host/lib/tui/usage.js';
import { App } from '../agent-host/lib/tui/app.js';
import { help } from '../agent-host/lib/tui/help.js';
import { decodeImages } from '../agent-host/lib/agents/image-input.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';
import { browse, history } from '../agent-host/lib/tui/sessions.js';
import { respond } from '../agent-host/lib/tui/requests.js';
import { launchArgs } from '../agent-host/lib/tui/config.js';
import { ownerActions } from '../agent-host/lib/service/owner-actions.js';
import { command, commands } from '../agent-host/lib/tui/commands.js';
import { trajectory, navigation } from '../agent-host/lib/tui/navigation.js';

test('help reserves Ctrl+A for line start and labels Alt+A as the agent shortcut', () => {
  const [shortcuts, actions] = help(commands);
  assert.ok(shortcuts.some(([, keys]) => keys === 'Ctrl+A / Ctrl+E'));
  assert.equal(actions.find(([name]) => name === '/agent')[1], 'Alt+A');
  const [, custom] = help(commands, { 'ctrl+a': 'agent', 'alt+a': 'switch' });
  assert.equal(custom.find(([name]) => name === '/agent')[1], '');
  assert.equal(custom.find(([name]) => name === '/switch')[1], 'Alt+A');
});

test('Hive follows the local daemon even from a remote chat and unsubscribes on exit', async () => {
  const device = (id, state) => ({ id, name: id, agents: [{ id: 'dsh', label: 'DSH', state }] });
  const frames = [];
  const app = new App(frame => frames.push(frame));
  app.link = { alias: 'lab', call: () => assert.fail('must not poll the foreground host') };
  let notify;
  app.links.set('', { watchHive: async listener => {
    notify = listener;
    return { devices: [device('home', 'Ready')] };
  } });
  const view = hive(app);
  await delay(0);
  const { menu } = frames.at(-1);
  assert.deepEqual(menu.rows.map(row => row.label), ['home']);
  notify({ devices: [device('home', 'Ready'), device('lab', 'Working'), device('phone', 'Waiting')] });
  const update = frames.at(-1);
  assert.equal(update.update, menu.id);
  assert.deepEqual(update.sessionRows.map(row => row.label), ['home', 'lab', 'phone']);
  assert.deepEqual(update.hive.activity.map(row => row.state), ['Ready', 'Working', 'Waiting']);
  assert.equal(update.sessionRows[1].detail, '1 active · 1 agent');
  const colors = update.hive.devices.map(d => d.color);
  assert.equal(new Set(colors).size, 3);
  notify({ devices: [device('home', 'Ready'), device('phone', 'Ready')] });
  assert.equal(frames.at(-1).hive.devices[1].color, colors[2]);
  app.ui.answer({ id: menu.id, index: 0 });
  await view;
  assert.equal(notify, null);
});

test('F2 switches agent and scopes history while leaving the global session picker intact', async () => {
  const frames = [];
  const app = new App((frame) => frames.push(frame));
  app.link = { alias: 'qh01', catalog: [] };
  app.agents = [
    { id: 'codex', installed: true, label: 'Codex' },
    { id: 'agy', installed: true, label: 'Antigravity', activeChannel: { name: 'Hub', transport: 'gateway' } },
  ];
  app.live = app.agents.map(({ id }) => ({ key: id + '/1', backendId: id, title: id + ' title', sessionId: '1' }));
  app.agent = 'codex';
  app.home();
  const sidebar = () => frames.findLast((v) => v.recent).recent;
  const history = () =>
    sidebar()
      .filter((row) => row.value.session)
      .map((row) => row.title);
  assert.deepEqual(history(), ['codex title']);
  assert.deepEqual(sidebar().slice(0, 3).map(row => row.value.action), ['host', 'hive', 'menu']);
  const agents = sidebar().filter((row) => row.value.action === 'agent');
  assert.deepEqual(
    agents.map((row) => row.detail),
    ['Official sign-in', 'Hub · Gateway'],
  );
  await app.input({ action: 'quick', name: 'agent', arg: agents[1].value.agent });
  assert.equal(app.agent, 'agy');
  assert.deepEqual(history(), ['agy title']);
  assert.equal(app.recent.length, 2);
  const count = frames.length;
  app.showRecent();
  assert.equal(frames.length, count);
});

test('switching sessions while a submit receipt is in flight keeps the last selection and the correct draft', async () => {
  const frames = [];
  const app = new App((v) => frames.push(v));
  const receipt = Promise.withResolvers();
  app.link = {
    alias: '',
    call: (m) => {
      assert.equal(m.op, 'submit');
      assert.equal(m.key, 'codex/1');
      return receipt.promise;
    },
  };
  app.key = 'codex/1';
  app.header = () => {};
  app.images.set(app.id, [{ name: 'first' }]);
  const first = app.id;
  const opened = [];
  app.open = async ({ key }) => {
    opened.push(key);
    app.key = key;
    app.images.set(app.id, [{ name: 'next' }]);
  };
  const sending = app.input({ text: 'hello', ticket: 1 });
  for (const key of ['codex/2', 'codex/3']) await app.input({ action: 'recent', value: { key } });
  assert.deepEqual(opened, []);
  receipt.resolve({ accepted: true });
  await sending;
  assert.deepEqual(opened, ['codex/3']);
  assert.equal(app.images.has(first), false);
  assert.deepEqual(app.images.get(app.id), [{ name: 'next' }]);
  assert.ok(frames.some((v) => v.accepted === 1));
  assert.ok(!frames.some((v) => v.rejected || v.notice));
});

test('switcher disambiguates identical session keys from different hosts', async () => {
  const make = (alias) => ({
    alias,
    snapshot: { hostName: 'Same name' },
    call: async () => ({ backends: [], live: [{ backendId: 'codex', key: 'codex/1', sessionId: '1', cwd: '/work' }] }),
  });
  const sent = [];
  const app = new App((v) => sent.push(v));
  app.link = make('');
  app.live = [];
  app.links = new Map([
    ['', app.link],
    ['lab', make('lab')],
  ]);
  app.open = (t) => t;
  const pending = command(app, 'switch');
  await delay(0);
  const { sessionRows: rows, update: id } = sent.at(-1);
  assert.equal(rows[0].host, 'Same name');
  assert.equal(rows[1].host, 'Same name');
  app.ui.answer({ id, value: rows[1].value });
  const target = await pending;
  assert.equal(target.host, 'lab');
  assert.equal(target.key, 'codex/1');
});

test('resume shows cached rows immediately and shares a slow catalog scan with Home', async () => {
  const sent = [];
  const app = new App((v) => sent.push(v));
  const backend = { id: 'codex', label: 'Codex', resumable: true };
  let scans = 0;
  let publish;
  app.link = {
    alias: 'lab',
    call: async (m, onFrame) => {
      if (m.op === 'list') return { backends: [backend], live: [] };
      scans++;
      assert.deepEqual(m, { op: 'catalog-watch', backend: 'codex' });
      publish = onFrame;
    },
    catalog: [{ sessionId: 't', backendId: 'codex', title: 'cached', cwd: '/work' }],
  };
  app.live = [];
  app.agents = [backend];
  app.agent = 'codex';
  const home = app.refreshRecent();
  const result = command(app, 'resume');
  assert.equal(sent[0].menu.rows[0].title, 'cached');
  await delay(0);
  assert.equal(scans, 1);
  publish({ backend: 'codex', sessions: [{ id: 'v', title: 'snapshot' }] });
  await home;
  await delay(0);
  assert.equal(sent.find((e) => e.update && !e.loading).sessionRows[0].title, 'snapshot');
  publish({ backend: 'codex', sessions: [{ id: 'v', title: 'fresh' }] });
  const latest = sent.at(-1);
  assert.equal(latest.sessionRows[0].title, 'fresh');
  app.open = (t) => t;
  app.ui.answer({ id: latest.update, value: latest.sessionRows[0].value });
  assert.equal((await result).session, 'v');
  await app.refreshRecent();
  assert.equal(scans, 1);
});

test('F2 subscribes when AGY becomes available, retains failed rows and ignores late pushes after switching', async () => {
  const frames = [], watchers = new Map();
  const app = new App(f => frames.push(f));
  const agy = { id: 'agy', label: 'Antigravity', installed: true, resumable: false };
  app.agent = agy.id;
  app.agents = [agy, { id: 'codex', label: 'Codex', installed: true, resumable: true }];
  app.link = { alias: 'lab', call: async (m, send) => {
    if (m.op === 'list') return { live: [], backends: app.agents };
    assert.equal(m.op, 'catalog-watch');
    if (m.active === false) watchers.delete(m.backend);
    else watchers.set(m.backend, send);
  } };
  const heading = () => frames.findLast(f => f.recent).recent.find(r => r.value.action === 'resume');
  await app.refreshRecent();
  assert.equal(watchers.size, 0);
  agy.resumable = true;
  await app.refresh();
  const send = watchers.get(agy.id);
  assert.equal(heading().loading, true);
  assert.equal(heading().title, 'Recent · ');
  send({ error: 'Session list unavailable' });
  assert.equal(heading().loading, undefined);
  assert.equal(heading().detail, 'Refresh failed');
  send({ sessions: [] });
  assert.equal(heading().title, 'Recent · 0');
  send({ sessions: [{ id: 'a' }, { id: 'b' }] });
  assert.equal(heading().title, 'Recent · 2');
  agy.status = 'degraded';
  await app.refresh();
  const agent = () => frames.findLast(f => f.recent).recent.find(r => r.value.action === 'agent' && r.value.agent === agy.id);
  assert.match(agent().detail, /Retrying/);
  assert.equal(heading().title, 'Recent · 2');
  agy.status = 'ready';
  await app.refresh();
  assert.doesNotMatch(agent().detail, /Retrying/);
  assert.equal(watchers.get(agy.id), send);
  send({ error: 'Session list unavailable' });
  assert.equal(heading().title, 'Recent · 2');
  assert.equal(heading().detail, 'Refresh failed');
  await app.switchAgent('codex');
  assert.deepEqual([...watchers.keys()], ['codex']);
  watchers.get('codex')({ sessions: [{ id: 'new' }] });
  send({ sessions: [{ id: 'stale' }] });
  assert.deepEqual(app.link.catalog.map(row => row.backendId), ['codex']);
});

test('workspace skills can be edited without overwriting concurrent changes', async (t) => {
  const cwd = await mkdtemp(join(tmpdir(), 'pua-skill-'));
  t.after(() => rm(cwd, { recursive: true, force: true }));
  const dir = join(cwd, '.agents/skills/demo');
  await mkdir(dir, { recursive: true });
  const path = join(dir, 'SKILL.md');
  await writeFile(path, 'one');
  const actions = ownerActions();
  const call = async (message) => {
    try {
      return { value: await actions[message.op](message) };
    } catch (e) {
      return { error: e.message };
    }
  };
  assert.ok((await call({ op: 'skill-files', cwd })).value.includes(path));
  const edit = { op: 'skill-save', path, original: 'one', text: 'two' };
  assert.equal((await call(edit)).error, undefined);
  assert.match((await call(edit)).error, /changed/);
  assert.match((await call({ ...edit, path: join(cwd, 'other') })).error, /Select/);
  assert.equal(await readFile(path, 'utf8'), 'two');
});

test('Todo uses the Nerd Font pending icon without rewriting task content', () => {
  const log = new Transcript();
  const items = [
    { status: 'completed', content: 'Fetch' },
    { status: 'in_progress', content: 'Review' },
    { status: 'pending', content: 'Check the literal ○' },
  ];
  log.apply({ events: [{ type: 'todo.write', items }] });
  assert.deepEqual(log.rows[0].items, items);
  assert.equal(trajectory(log), '✓ Fetch\n› Review\n Check the literal ○');
});

test('Todo updates in place, freezes unfinished work and starts a new plan next turn', () => {
  const log = new Transcript();
  const plan = status => ({ type: 'todo.write', items: [{ status, content: 'review' }] });
  log.apply({ events: [{ type: 'turn.start' }, plan('pending')] });
  assert.deepEqual(log.apply({ events: [plan('in_progress')] }), [[0, log.rows[0]]]);
  const edits = log.apply({ events: [{ type: 'turn.end', outcome: 'interrupted' }] });
  assert.equal(edits[0][1].done, true);
  assert.equal(log.rows[0].items[0].status, 'in_progress');
  log.apply({ events: [{ type: 'turn.start' }, plan('pending'), plan('completed')] });
  assert.equal(log.rows.filter(row => row.kind === 'plan').length, 2);
  assert.equal(log.rows.at(-1).items[0].status, 'completed');
});

test('streamed replies append only the new text after the initial batch, then accept canonical edits', () => {
  const log = new Transcript();
  const delta = (text, attemptId = 'one') => ({ type: 'assistant.delta', attemptId, delta: { kind: 'text', text } });
  const send = (...events) => log.apply({ events });
  const photo = '![Todo](sandbox:/mnt/data/chart.png)';
  assert.deepEqual(send(delta(photo), delta(' A')), [[0, { kind: 'assistant', text: photo + ' A' }]]);
  assert.deepEqual(send(delta(' B'), delta(' C')), [[0, { append: ' B C' }]]);
  assert.equal(log.rows[0].text, photo + ' A B C');
  assert.deepEqual(send(delta('other', 'two'), delta(' D')), [
    [1, { kind: 'assistant', text: 'other' }], [0, { append: ' D' }],
  ]);
  const edits = send(delta(' E'), { type: 'assistant.message', attemptId: 'one', text: photo + ' final' });
  assert.equal(edits[0][1].text, photo + ' final');
  assert.equal(log.rows[1].text, 'other');
});

test('streamed and committed assistant text share a row even across interruptions', () => {
  const log = new Transcript();
  log.apply({
    events: [
      { type: 'assistant.delta', attemptId: '1', delta: { kind: 'text', text: 'hel' } },
      { type: 'assistant.delta', attemptId: '1', delta: { kind: 'text', text: 'lo' } },
      { type: 'user.message', text: '插话' },
      { type: 'assistant.message', attemptId: '1', blocks: [{ type: 'text', text: 'hello!' }] },
      { type: 'pending.changed', items: [{ text: 'next' }] },
    ],
  });
  assert.deepEqual(
    log.messages().map((m) => m.text),
    ['hello!', '插话'],
  );
  assert.equal(log.queued.length, 1);
  assert.match(log.markdown(), /## You\n\n插话/);
});

test('copy uses original Markdown and stays within the requested prompt', async () => {
  const log = new Transcript();
  const markdown = '  **完整**\n\n```js\n\tconst x = 1;\n```\n';
  log.apply({ events: [
    { type: 'user.message', text: 'first' },
    { type: 'assistant.message', text: 'checking' },
    { type: 'tool.call', callId: 'x', name: 'shell' },
    { type: 'tool.result', callId: 'x', text: 'not an answer' },
    { type: 'assistant.delta', attemptId: 'a', delta: { kind: 'text', text: 'partial' } },
    { type: 'assistant.message', attemptId: 'a', blocks: [
      { type: 'reasoning', text: 'private' }, { type: 'text', text: markdown },
    ] },
    { type: 'turn.end' },
    { type: 'user.message', text: 'interrupted' },
    { type: 'assistant.delta', attemptId: 'b', delta: { kind: 'text', text: 'discard' } },
    { type: 'assistant.attempt.end', attemptId: 'b', outcome: 'aborted' },
    { type: 'user.message', text: 'last' },
    { type: 'assistant.message', text: 'final' },
    { type: 'assistant.message', parentCallId: 'nested', text: 'worker' },
    { type: 'user.message', text: 'unanswered' },
  ] });
  assert.equal(log.reply(0), markdown);
  assert.equal(log.reply(5), undefined);
  assert.equal(log.reply(7), 'final');
  assert.equal(log.reply(9), undefined);
  assert.equal(log.reply(), 'final');
  const frames = [];
  const app = new App(msg => frames.push(msg));
  await app.input({ ticket: 1, text: '/copy' });
  assert.deepEqual(frames, [{ accepted: 1 }, { notice: 'No reply to copy' }]);
  app.log = log;
  app.link = { alias: 'lab' };
  await app.input({ action: 'copy', draft: app.id, prompt: 5 });
  assert.deepEqual(frames.at(-1), { notice: 'No reply for this prompt' });
  await app.input({ action: 'copy', draft: 'another chat', prompt: 0 });
  assert.equal(frames.length, 3);
});

test('copying a formula or code block uses the local terminal clipboard only in the current session', async () => {
  const frames = [];
  const app = new App(msg => frames.push(msg));
  app.link = { alias: 'lab' };
  const text = String.raw`\frac{n(n+1)}{2}`;
  const { SSH_TTY, TMUX } = process.env;
  try {
    process.env.SSH_TTY = 'test';
    delete process.env.TMUX;
    await app.input({ action: 'copyFormula', draft: 'another chat', text });
    assert.deepEqual(frames, []);
    await app.input({ action: 'copyFormula', draft: app.id, text });
    assert.deepEqual(frames, [{ terminalCopy: text }, { notice: 'Sent LaTeX to terminal clipboard' }]);
    const code = 'if ready:\n\tprint("中文")  \n';
    frames.length = 0;
    await app.input({ action: 'copyBlock', draft: 'other', text: code });
    await app.input({ action: 'copyBlock', draft: app.id, text: code });
    assert.deepEqual(frames, [{ terminalCopy: code }, { notice: 'Sent code block to terminal clipboard' }]);
  } finally {
    if (SSH_TTY === undefined) delete process.env.SSH_TTY;
    else process.env.SSH_TTY = SSH_TTY;
    if (TMUX !== undefined) process.env.TMUX = TMUX;
  }
});

test('failed commands remain foldable tools, independent of session errors', () => {
  const log = new Transcript();
  log.apply({
    events: [
      { type: 'tool.call', callId: 'a', name: 'sh', presentation: { command: 'run\ncheck.lua' } },
      { type: 'tool.output', callId: 'a', text: 'stderr' },
      { type: 'tool.result', callId: 'a', isError: true },
      { type: 'error', message: 'Connection lost' },
    ],
  });
  assert.deepEqual(log.rows, [
    { kind: 'tool', name: 'sh', shell: true, summary: ['run', 'check.lua'], text: 'sh  run\ncheck.lua', body: 'stderr', done: true, failed: true },
    { kind: 'error', text: 'Connection lost' },
  ]);
  assert.match(trajectory(log), /× sh  run\ncheck.lua[\s\S]*stderr/);
});

test('running, waiting and historical sessions use the live key only once', async () => {
  const link = { call: async () => ({ sessions: [{ id: 'a' }, { id: 'b', updatedAt: 1 }] }) };
  const rows = await history(
    link,
    [{ id: 'codex', resumable: true }],
    [{ key: 'codex/a', status: 'running', backendId: 'codex', sessionId: 'a', lastActive: 4 }],
  );
  assert.equal(rows.length, 2);
  assert.equal(rows[0].key, 'codex/a');
  assert.deepEqual(launchArgs({ host: 'qh01', agent: 'codex', session: 'a', cwd: '/data/with spaces' }).slice(2), [
    '--host',
    'qh01',
    'attach',
    '--agent',
    'codex',
    '--session',
    'a',
    '--cwd',
    '/data/with spaces',
  ]);
});

test('a turn can be steered, queued and cancelled by instance and token', async () => {
  const calls = [];
  const a = new App(() => {});
  a.key = 'test/1';
  a.link = { alias: 'lab' };
  a.caps = { steer: true };
  a.log.apply({ activeTurn: { turn: 3, turnToken: 5 }, instanceId: 'live' });
  a.call = async (op, data) => {
    calls.push({ op, ...data });
    return { accepted: true };
  };
  await a.send('steer');
  await a.send('next', true);
  a.caps.steer = false;
  await a.send('queued');
  await a.input({ action: 'stop', target: { instanceId: 'live', turnToken: 4 } });
  await a.input({ action: 'stop', target: { instanceId: 'old', turnToken: 5 } });
  assert.equal(calls.length, 3);
  await a.input({ action: 'stop', target: { instanceId: 'live', turnToken: 5 } });
  assert.deepEqual(
    calls.slice(0, 3).map((c) => c.placement),
    ['steer', 'followup', 'followup'],
  );
  assert.deepEqual(calls[3], { op: 'cancel', target: { instanceId: 'live', turnToken: 5 } });
});
test('file browser references the current host folder while workspace mode returns its path', async () => {
  for (const folders of [false, true]) {
    const frames = [];
    const app = new App((frame) => frames.push(frame));
    app.cwd = '/work';
    const sub = '/work/A "folder"';
    app.link = {
      alias: 'remote',
      call: async ({ cwd }) => ({
        cwd,
        parent: '/work',
        files: cwd === sub ? [{ name: '1.jpg', path: sub + '/1.jpg' }] : [{ name: 'A "folder"', dir: true, path: sub }],
      }),
    };
    const run = browse(app, folders);
    await delay(0);
    const root = frames.at(-1).menu;
    app.ui.answer({ id: root.id, index: root.rows.findIndex((row) => row.label.endsWith('A "folder"')) });
    await delay(0);
    const dir = frames.at(-1).menu;
    assert.equal(dir.title, sub);
    assert.equal(dir.rows[0].label, folders ? 'Select this folder' : 'Reference this folder');
    assert.equal(dir.rows.some((row) => row.label.endsWith('1.jpg')), !folders);
    app.ui.answer({ id: dir.id, index: 0 });
    assert.equal(await run, folders ? sub : undefined);
    if (!folders) assert.equal(frames.at(-1).insert, '@' + JSON.stringify(sub) + ' ');
  }
});

test('questions keep the complete prompt visible when switching to a custom answer', async () => {
  const frames = [];
  const app = new App((frame) => frames.push(frame));
  const question = '请复查'.repeat(55);
  const part = { question, header: 'Check', id: 'q', detail: 'Details', options: [{ label: '确认' }] };
  app.log.apply({ events: [{ type: 'question.request', request: { requestId: 'a', questions: [part] } }] });
  app.call = async (op, data) => {
    assert.equal(op, 'question');
    assert.equal(data.answers.answers[0].custom, '回答');
  };
  const run = respond(app);
  const menu = frames.at(-1).menu;
  assert.equal(menu.title, 'Queued question');
  assert.equal(menu.detailDivider, true);
  assert.equal(menu.detailMarkdown, true);
  assert.equal(menu.detail, ['Check', question, 'Details'].join('\n'));
  assert.equal(menu.rows[0].label, '确认');
  app.ui.answer({ id: menu.id, index: 1 });
  await delay(0);
  const prompt = frames.at(-1).menu;
  assert.equal(prompt.title, menu.title);
  assert.equal(prompt.detailDivider, true);
  assert.equal(prompt.detailMarkdown, true);
  assert.equal(prompt.detail, menu.detail);
  assert.deepEqual(prompt.referenceRows, [{ label: '确认', detail: '' }]);
  app.ui.answer({ id: prompt.id, text: '回答' });
  await run;
});

test('custom replies keep all choices and selected marks without exposing menu actions', async () => {
  const frames = [];
  const app = new App(frame => frames.push(frame));
  const part = {
    id: 'q', question: 'Choose targets', multiSelect: true,
    options: [{ label: 'Linux', description: 'Desktop' }, { label: 'Android', description: 'Phone' }],
  };
  app.log.apply({ events: [{ type: 'question.request', request: { requestId: 'a', questions: [part] } }] });
  const calls = [];
  app.call = async (op, data) => calls.push([op, data]);
  const run = respond(app);
  const answer = async result => {
    app.ui.answer({ id: frames.at(-1).menu.id, ...result });
    await delay(0);
    return frames.at(-1).menu;
  };
  await answer({ index: 1 });
  const prompt = await answer({ index: 3, filter: 'type' });
  assert.deepEqual(prompt.referenceRows, [
    { label: 'Linux', detail: 'Desktop' },
    { label: '✓ Android', detail: 'Phone' },
  ]);
  assert.equal(prompt.input, true);
  assert.equal(prompt.rows, undefined);
  assert.equal(prompt.value, '');
  const back = await answer({ cancel: true });
  assert.equal(back.rows[2].label, '✓ Android');
  assert.equal(back.selected, 3);
  assert.equal(calls.length, 0);
  await answer({ index: 3 });
  await answer({ text: 'Also tablet' });
  await run;
  assert.deepEqual(calls, [['question', {
    requestId: 'a', answers: { answers: [{ id: 'q', selected: ['Android'], custom: 'Also tablet' }] },
  }]]);
});

test('queued questions keep progress and long headers inside the border', async () => {
  const frames = [];
  const app = new App(frame => frames.push(frame));
  const header = 'Long header '.repeat(30);
  const questions = ['First?', 'Second?'].map(question => ({ id: question, header, question, options: [{ label: 'Yes' }] }));
  app.log.apply({ events: [
    { type: 'question.request', request: { requestId: 'multi', questions } },
    { type: 'ask.request', id: 'free', title: header },
  ] });
  app.call = async () => {};
  const run = respond(app);
  for (const [i, part] of questions.entries()) {
    const { menu } = frames.at(-1);
    assert.equal(menu.title, 'Queued question');
    assert.equal(menu.detail, [`Question ${i + 1} of 2`, header, part.question].join('\n'));
    app.ui.answer({ id: menu.id, index: 0 });
    await delay(0);
  }
  await run;
  const free = respond(app);
  const { menu } = frames.at(-1);
  assert.equal(menu.title, 'Queued question');
  assert.equal(menu.detailDivider, true);
  assert.equal(menu.detailMarkdown, true);
  assert.equal(menu.detail, header);
  app.ui.answer({ id: menu.id, text: 'OK' });
  await free;
});

test('shared Codex notices are English without translating conversation text or losing server details', () => {
  const log = new Transcript();
  const text = '模型长时间无响应，可按 Esc 中断';
  log.apply({
    events: [
      { type: 'user.message', text },
      { type: 'notice', level: 'warning', key: 'codex-model-stalled', text: 'The model has not responded for a long time; press Esc to interrupt', localizedText: { zh: text } },
      { type: 'notice', level: 'warning', key: 'mcp:docs', text: 'MCP server docs failed to start: timeout (30s)' },
      { type: 'notice', level: 'warning', key: 'custom', text: '保留原文' },
      { type: 'error', message: 'Could not start Codex: ENOENT' },
    ],
  });
  assert.equal(log.rows[0].text, text);
  assert.match(log.rows[1].text, /press Esc to interrupt/i);
  assert.equal(log.rows[2].text, 'MCP server docs failed to start: timeout (30s)');
  assert.equal(log.rows[3].text, '保留原文');
  assert.equal(log.rows[4].text, 'Could not start Codex: ENOENT');
});

test('questions, approvals and a decision from another window settle by request ID', async () => {
  const frames = [];
  const a = new App(frame => frames.push(frame));
  const log = a.log;
  const req = (id) => ({ requestId: id, questions: [{ question: 'Select', id: 'q', options: [{ label: 'Yes' }] }] });
  log.apply({
    events: [
      { type: 'question.request', request: req('q1') },
      {
        type: 'permission.request',
        request: { requestId: 'p1', options: [{ kind: 'allow-once', id: 'allow', label: 'Allow' }] },
      },
    ],
  });
  const calls = [];
  a.call = async (op, data) => calls.push({ op, ...data });
  for (let i = 0; i < 2; i++) {
    const pending = respond(a);
    assert.equal(frames.at(-1).menu.detailDivider, true);
    a.ui.answer({ id: a.ui.active.id, index: 0 });
    await pending;
  }
  assert.deepEqual(calls[0].answers.answers[0].selected, ['Yes']);
  assert.equal(calls[1].decision.kind, 'allow-once');
  log.apply({
    events: [
      { type: 'question.request', request: req('q2') },
      { type: 'question.settled', requestId: 'q2' },
    ],
  });
  assert.equal(log.pending.size, 0);
});

const exec = promisify(execFile);
const cli = fileURLToPath(new URL('../agent-host/bin/pua.js', import.meta.url));
const renderer = process.env.PUA_TUI_BIN;
test(
  'tmux: shell-independent home, independent drafts, fork, split, restore and disconnect',
  { skip: !renderer || process.platform !== 'linux', timeout: 60000 },
  async (t) => {
    await access(renderer);
    const home = await mkdtemp(join(tmpdir(), 'pua terminal '));
    const socket = join(home, 'socket');
    const env = {
      HOME: home,
      LANG: 'C.UTF-8',
      TERM: 'xterm-256color',
      PATH: [dirname(process.execPath), '/usr/bin', '/bin'].join(':'),
      PUA_ENTRY: cli,
      PUA_NO_HOST_ENV_PROBE: '1',
      PUA_TUI_BIN: renderer,
    };
    const run = (cmd, ...args) => exec(cmd, args, { env, cwd: home }).then((r) => r.stdout);
    const tm = (...args) => run('tmux', '-f', '/dev/null', '-S', socket, ...args);
    const pua = (...args) => run(process.execPath, cli, ...args);
    t.after(async () => {
      await tm('kill-server').catch(() => {});
      await pua('stop').catch(() => {});
      await rm(home, { recursive: true, force: true });
    });
    await pua('start');
    const host = await findHost(join(home, '.pua/agents'));
    const rpc = async (m) => (await callHost(host, '/pua/cli', { method: 'POST', body: JSON.stringify(m) })).json();
    const script = join(home, 'echo.cjs');
    await writeFile(
      script,
      `
      require('node:fs').writeFileSync(process.env.HOME+'/last-launch',JSON.stringify(process.argv.slice(2)));
      if(process.argv.includes('--version')){console.log('1.0.0');process.exit();}
      require('node:readline').createInterface({input:process.stdin}).on('line',line=>{
        const {id,method,params}=JSON.parse(line);
        function reply(result){console.log(JSON.stringify({jsonrpc:'2.0',id,result}));}
        if(method==='initialize')return reply({protocolVersion:1,agentCapabilities:{
          loadSession:true,sessionCapabilities:{list:{},title:{},archive:{},fork:{},close:{}}
        },authMethods:[]});
        const fs=require('node:fs'), file=process.env.HOME+'/echo-sessions';
        const sessions=fs.existsSync(file)?JSON.parse(fs.readFileSync(file,'utf8')):{};
        if(method==='session/list')return reply({sessions:Object.values(sessions)});
        function save(sessionId,fields){
          sessions[sessionId]={...sessions[sessionId],sessionId,...fields,updatedAt:new Date().toISOString()};
          fs.writeFileSync(file,JSON.stringify(sessions));
        }
        if(method==='session/set_title'){save(params.sessionId,{title:params.title});return reply({});}
        if(method==='session/archive'||method==='session/unarchive'){
          save(params.sessionId,{archived:method==='session/archive'});return reply({});
        }
        const controls={
          models:{currentModelId:'m',availableModels:[{modelId:'m',name:'Model'}]},
          modes:{currentModeId:'normal',availableModes:[{id:'normal',name:'Normal'}]}
        };
        if(method==='session/new'||method==='session/fork'){
          const sessionId=(method==='session/new'?'t-':'fork-')+process.pid;
          save(sessionId,{cwd:params.cwd});
          return reply({sessionId,...controls});
        }
        if(method==='session/load') {
          const text=[(fs.existsSync(process.env.HOME+'/restarted')?'restored ':'loaded ')+params.sessionId,sessions[params.sessionId]?.answer].filter(Boolean).join('\\n');
          const update={sessionUpdate:'agent_message_chunk',content:{type:'text',text}};
          console.log(JSON.stringify({jsonrpc:'2.0',method:'session/update',params:{sessionId:params.sessionId,update}}));
          return reply(controls);
        }
        if(method==='session/prompt'){
          const answer=params.prompt.at(-1).text==='scroll-test'?Array.from({length:80},(_,i)=>'scrollback-row-'+i).join('\\n'):'echo '+params.prompt.at(-1).text;
          const chunk = (sessionUpdate, text) => {
            const update = {sessionUpdate,content:{type:'text',text}};
            console.log(JSON.stringify({jsonrpc:'2.0',method:'session/update',params:{sessionId:params.sessionId,update}}));
          };
          if (answer === 'echo slow-turn') {
            chunk('agent_thought_chunk', 'phase-one\\nphase-two\\nphase-three\\nphase-four');
            let generating = false;
            const check = setInterval(() => {
              if (!generating && require('node:fs').existsSync(process.env.HOME+'/generate')) {
                generating = true;
                chunk('agent_message_chunk', answer);
              }
              if (!require('node:fs').existsSync(process.env.HOME+'/done')) return;
              clearInterval(check);
              reply({stopReason:'end_turn'});
            }, 50);
            return;
          }
          save(params.sessionId,{answer});
          chunk('agent_message_chunk', answer);
          return reply({stopReason:'end_turn'});
        }
        if(id!=null)reply({});
      });`,
    );
    const agent = await rpc({
      op: 'custom-agent-add',
      agent: { label: 'Test Echo', command: process.execPath, args: [script] },
    });
    const workspace = join(home, 'Example Project');
    await mkdir(workspace);
    const send = (id, ...keys) => tm('send-keys', '-t', id, '--', ...keys);
    const screen = (id) => tm('capture-pane', '-t', id, '-p');
    async function expect(id, text) {
      for (let i = 0; i < 100; i++) {
        if ((await screen(id).catch(() => '')).includes(text)) return;
        await delay(60);
      }
      assert.fail(text + ' missing in ' + (await screen(id)));
    }
    await tm('new-session', '-d', '-s', 'test', '-x', '106', '-y', '28', '/bin/sh');
    await tm('select-pane', '-t', '%0', '-T', 'Shell ##1');
    await tm('set-option', '-t', '%0', 'set-titles-string', '#S · #T');
    const titleState = () => tm('display-message', '-p', '-t', '%0',
      '#{pane_title}|#{set-titles}|#{set-titles-string}|#{focus-events}');
    const beforeTitles = await titleState();
    await send('%0', 'node "$PUA_ENTRY" --agent ' + agent.id, 'Enter');
    await expect('%0', 'Select before sending');
    const homeScreen = await screen('%0');
    assert.ok(homeScreen.includes('F2 Agents'));
    assert.ok(!homeScreen.includes('Recent sessions'));
    await expect('%0', '›  Test Echo');
    await send('%0', 'l');
    await expect('%0', 'Launch arguments');
    await send('%0', '/launch');
    await expect('%0', '› Launch arguments');
    await send('%0', 'Enter');
    await expect('%0', 'Next process on');
    await send('%0', '--arg "hello world"', 'Enter');
    await expect('%0', 'Launch arguments saved');
    assert.deepEqual(await rpc({ op: 'backend-launch-args', backend: agent.id }), { args: '--arg "hello world"' });
    await send('%0', 'G', 'j', 'l');
    await expect('%0', 'Switch host');
    assert.ok(!(await screen('%0')).includes('l manage'));
    await expect('%0', '✓ ' + hostname());
    await send('%0', 'h');
    await expect('%0', 'F2 Agents');
    await send('%0', 'j', 'l');
    await expect('%0', 'Devices');
    await expect('%0', 'Activity');
    await expect('%0', 'Honeycomb');
    for (const name of ['Device clusters', 'Device hub', 'Agent matrix', 'Honeycomb']) {
      await send('%0', 'v');
      await expect('%0', name);
    }
    await send('%0', 'h');
    await expect('%0', 'F2 Agents');
    await send('%0', 'j', 'l');
    await expect('%0', '  Agents');
    await expect('%0', '  Settings');
    await expect('%0', '  Maintenance');
    await send('%0', 'j', 'j', 'Enter');
    await expect('%0', 'Servers and agent access');
    await send('%0', 'h');
    await expect('%0', '›   MCP');
    await send('%0', 'k', 'l');
    await expect('%0', '+ Add channel');
    await send('%0', 'l');
    await expect('%0', 'Add a channel');
    await expect('%0', 'OpenAI Responses');
    await send('%0', 'l');
    await expect('%0', 'api.deepseek.com');
    await send('%0', 'h');
    await expect('%0', '‹ Custom ›');
    await send('%0', 'Right');
    await expect('%0', 'api.deepseek.com');
    await send('%0', 'Tab', 'Tab', 'Enter', 'demo-note', 'Tab');
    await expect('%0', 'demo-note');
    await send('%0', 'BTab');
    await expect('%0', '› Note');
    await send('%0', 'Escape');
    await expect('%0', '› + Add channel');
    await send('%0', 'h');
    await expect('%0', '› 󰒍  Model channels');
    await send('%0', 'j', 'j', 'j', 'l');
    await expect('%0', 'Terminal and tmux titles');
    await send('%0', 'h');
    await expect('%0', '›   Windows');
    await send('%0', 'h');
    await expect('%0', 'F2 Agents');
    await send('%0', 'F2', 'F3');
    await expect('%0', 'Trajectory');
    await send('%0', 'j', 'j', 'k', 'k', 'l');
    await expect('%0', 'j/k scroll');
    await send('%0', 'h');
    await expect('%0', 'Trajectory');
    await send('%0', 'F3', 'tail', 'C-a', 'head');
    await expect('%0', 'headtail');
    await send('%0', 'C-c', 'M-a');
    await expect('%0', 'Choose agent');
    await send('%0', 'Escape');
    await expect('%0', 'Select before sending');
    await send('%0', 'F2', 'Tab', '/worksp');
    await expect('%0', 'Ctrl+L complete');
    await send('%0', 'C-l', 'demo');
    await expect('%0', '/workspace demo');
    await send('%0', 'C-c', 'F2');
    const settings = join(home, '.pua/config/tui/settings.json');
    await send('%0', '/theme', 'Enter');
    await expect('%0', '› Terminal');
    await expect('%0', 'Tokyo Night');
    await expect('%0', 'Monochrome');
    await send('%0', 'Down', 'Enter');
    await expect('%0', 'Select before sending');
    assert.equal(JSON.parse(await readFile(settings, 'utf8')).theme, 'tide');
    await send('%0', '/settings', 'Enter');
    await expect('%0', '  Colors');
    await send('%0', 'Down', 'Enter');
    await expect('%0', '› Tide');
    await send('%0', 'Up', 'Enter');
    await expect('%0', 'Select before sending');
    assert.equal(JSON.parse(await readFile(settings, 'utf8')).theme, 'terminal');
    const toggleTitles = async (enable, expected) => {
      await send('%0', '/titles', 'Enter');
      await expect('%0', 'Terminal and tmux titles');
      await send('%0', enable ? 'Home' : 'Down', 'Enter');
      await expect('%0', 'Select before sending');
      for (let i = 0; i < 40 && await titleState() !== expected; i++) await delay(50);
      assert.equal(await titleState(), expected);
    };
    const puaTitles = ' PUA|1|#T|1\n';
    assert.equal(await titleState(), puaTitles);
    await toggleTitles(false, beforeTitles);
    await toggleTitles(true, puaTitles);
    await send('%0', '/settings', 'Enter');
    await expect('%0', 'Mouse capture');
    await send('%0', 'h');
    await expect('%0', 'Select before sending');
    await send('%0', '/hive agent matrix', 'Enter');
    await expect('%0', 'Agent matrix');
    await send('%0', 'Escape');
    await expect('%0', 'Select before sending');
    assert.equal(JSON.parse(await readFile(settings, 'utf8')).hiveLayout, 'D');
    await send('%0', '/hive', 'Enter');
    await expect('%0', 'Agent matrix');
    await send('%0', 'Escape');
    await expect('%0', 'Select before sending');
    await send('%0', '/hive device clusters', 'Enter');
    await expect('%0', 'Device clusters');
    await send('%0', 'Escape');
    await expect('%0', 'Select before sending');
    await send('%0', '/help', 'Enter');
    await expect('%0', '─┼─');
    await send('%0', 'PageDown');
    await expect('%0', 'Ctrl+B / Ctrl+F');
    await send('%0', 'G');
    await expect('%0', 'Leave this window');
    await send('%0', 'Escape');
    await expect('%0', 'Select before sending');
    await send('%0', '/workspace ' + workspace, 'Enter');
    await expect('%0', 'Workspace   ' + workspace);
    await send('%0', '第一轮', 'Enter');
    await expect('%0', 'echo 第一轮');
    assert.deepEqual(JSON.parse(await readFile(join(home, 'last-launch'), 'utf8')), ['--arg', 'hello world']);
    await send('%0', 'F2');
    await expect('%0', 'Test Echo · Examp');
    await send('%0', 's');
    await expect('%0', 's Sort by time');
    assert.equal(JSON.parse(await readFile(settings, 'utf8')).sessionOrder, 'name');
    await send('%0', 's');
    await expect('%0', 's Sort by name');
    await send('%0', 'l');
    await expect('%0', 'Move to another agent');
    await expect('%0', 'Model & effort');
    await expect('%0', 'Session mode');
    assert.doesNotMatch(await screen('%0'), /Permission mode/);
    await send('%0', 'jjl');
    await expect('%0', 'Search this conversation');
    await send('%0', 'h');
    await expect('%0', 'Move to another agent');
    await send('%0', 'j', 'Enter');
    await expect('%0', 'Title');
    await send('%0', 'C-u', 'first-chat', 'Enter');
    await expect('%0', '󰸳 first-chat');
    await send('%0', 'l');
    await expect('%0', 'Fork conversation');
    await send('%0', 'jjjj', 'Enter');
    await expect('%0', '󰐃 first-chat');
    await send('%0', 'l');
    await expect('%0', 'Unpin');
    await expect('%0', 'Close idle session');
    await send('%0', 'jjjjjjjj', 'Enter');
    await expect('%0', 'Archived · 1');
    assert.deepEqual((await rpc({ op: 'sessions', backend: agent.id })).sessions.map(s => [s.title,s.archived]), [['first-chat',true]]);
    assert.doesNotMatch(await screen('%0'), /󰐃 first-chat/);
    await send('%0', 'G', 'Enter');
    await expect('%0', '󰐃 first-chat');
    await send('%0', 'G', 'l');
    await expect('%0', 'Unarchive');
    await send('%0', '/unarchive', 'Enter');
    await expect('%0', 'Recent · 1');
    await send('%0', 'G', 'l');
    await expect('%0', 'Unpin');
    await send('%0', '/unpin', 'Enter');
    await expect('%0', ' first-chat');
    await send('%0', 'h', 'F2', 'C-r');
    await expect('%0', 'Resume session');
    await expect('%0', 'Example Project');
    await send('%0', 'C-o');
    await expect('%0', 'New tmux window');
    await send('%0', 'Escape');
    await expect('%0', 'Resume session');
    await expect('%0', 'first-chat');
    await send('%0', 'Escape');
    await expect('%0', 'echo 第一轮');
    await send('%0', '/fork forked', 'Enter');
    await expect('%0', 'forked');
    await send('%0', 'C-o');
    await expect('%0', 'New tmux window');
    await send('%0', 'C-n', 'Enter');
    await expect('%1', 'forked');
    await send('%0', 'unsent', 'F2');
    await expect('%0', 'first-chat');
    await send('%0', 'G', 'l');
    await expect('%0', 'Model & effort');
    await send('%0', 'jjl');
    await expect('%0', 'More · first-chat');
    await send('%0', 'Enter');
    await expect('%0', 'Status ·');
    await send('%0', 'Escape');
    await expect('%0', 'More · first-chat');
    await send('%0', 'h');
    await expect('%0', 'Model & effort');
    await send('%0', 'h');
    await expect('%0', 'unsent');
    await send('%0', 'h', 'F2');
    await send('%1', 'another window', 'Enter');
    await expect('%0', 'another window');
    assert.ok((await screen('%0')).includes('unsent'));
    assert.ok(!(await screen('%1')).includes('unsent'));
    await send('%0', 'C-u', 'C-o');
    await expect('%0', 'Split to the right');
    await send('%0', 'Down', 'Down', 'Enter');
    await expect('%2', 'forked');
    await send('%1', '/layout my-layout', 'Enter');
    const layout = join(home, '.pua/config/tui/layout-my-layout.json');
    for (let i = 0; i < 50; i++) {
      if (
        await access(layout).then(
          () => true,
          () => false,
        )
      )
        break;
      await delay(50);
    }
    const windows = JSON.parse(await readFile(layout));
    assert.deepEqual(
      windows.map((w) => w.targets.length),
      [2, 1],
    );
    await send('%1', '/restore my-layout', 'Enter');
    await expect('%5', 'forked');
    await send('%1', 'slow-turn', 'Enter');
    await expect('%1', 'Thinking (');
    await expect('%1', '╰ phase-four');
    await send('%1', 'Escape');
    await expect('%1', '› Keep running');
    await send('%1', 'Down');
    await expect('%1', '› Interrupt');
    await send('%1', 'Escape');
    await expect('%1', '╰ phase-four');
    assert.doesNotMatch(await screen('%1'), /phase-one/);
    await writeFile(join(home, 'generate'), '');
    await expect('%1', 'echo slow-turn');
    await expect('%1', 'Generating (');
    await expect('%1', '✓ Thinking');
    assert.doesNotMatch(await screen('%1'), /phase-four/);
    await send('%1', 'C-t');
    await expect('%1', 'phase-one');
    await send('%1', 'C-t');
    await send('%1', 'F2');
    await expect('%1', ' forked');
    await send('%1', 'G', 'Enter');
    await expect('%1', '󰸳 first-chat');
    await expect('%1', 'PUA  first-chat');
    await expect('%1', ' forked');
    await writeFile(join(home, 'done'), '');
    await expect('%1', '󰸳 forked');
    await send('%1', 'Tab', 'k', 'Enter');
    await expect('%1', 'PUA  forked');
    await expect('%1', 'F2 Agents');
    await send('%1', 'F2');
    await tm('resize-window', '-t', '%1', '-x', '42', '-y', '12');
    await expect('%1', 'forked');
    await send('%1', 'scroll-test', 'Enter');
    await expect('%1', 'scrollback-row-79');
    assert.equal((await tm('display-message', '-p', '-t', '%1', '#{alternate_on}')).trim(), '1');
    assert.doesNotMatch(await tm('capture-pane', '-p', '-t', '%1', '-S', '-'), /scrollback-row-0\b/);
    await tm('resize-window', '-t', '%1', '-x', '155', '-y', '35');
    await expect('%1', 'scrollback-row-79');
    const fullReply = Array.from({ length: 80 }, (_, i) => 'scrollback-row-' + i).join('\n');
    await send('%1', '/copy', 'Enter');
    await expect('%1', 'Copied reply via tmux');
    assert.equal(await tm('save-buffer', '-'), fullReply);
    await send('%1', 'F2');
    await expect('%1', 'F2 Agents');
    await tm('resize-window', '-t', '%1', '-x', '196', '-y', '50');
    await expect('%1', '─'.repeat(196 - 49 - 4));
    await expect('%1', 'Test Echo · Example Project');
    await send('%1', 'F3');
    await expect('%1', 'F3 Details');
    const shell = (await tm('new-window', '-P', '-F', '#{pane_id}', '/bin/sh')).trim();
    await tm('select-window', '-t', '%1');
    await tm('copy-mode');
    await delay(150);
    assert.equal((await tm('display-message', '-p', '-t', '%1', '#{pane_mode}')).trim(), 'copy-mode');
    await tm('send-keys', '-t', '%1', '-X', 'cancel');
    await send('%1', 'F1');
    await expect('%1', 'i block');
    await send('%1', 'b');
    await expect('%1', 'scrollback-row-0');
    const reading = await screen('%1');
    assert.ok(reading.includes('F2 Agents') && reading.includes('F3 Details'));
    assert.ok(!reading.includes('scrollback-row-79'));
    await send('%1', 'G', '[', '[', 'c');
    await expect('%1', 'Copied reply via tmux');
    assert.equal(await tm('save-buffer', '-'), 'echo slow-turn');
    await send('%1', 'v', 'v');
    await expect('%1', 'BLOCK');
    await send('%1', 'Enter');
    await expect('%1', 'Prompt actions');
    assert.doesNotMatch(await screen('%1'), /Fork after reply/);
    await send('%1', 'Escape');
    await expect('%1', 'BLOCK');
    await send('%1', 'y');
    await expect('%1', 'Copied prompt via tmux');
    assert.equal(await tm('save-buffer', '-'), 'slow-turn');
    await send('%1', 'j', 'y');
    await expect('%1', 'Copied selection via tmux');
    assert.equal(await tm('save-buffer', '-'), 'echo slow-turn');
    await send('%1', ']');
    await expect('%1', 'scroll-test');
    await expect('%1', 'BLOCK');
    await send('%1', 'v', '[');
    await expect('%1', 'VISUAL · 3');
    await send('%1', ']');
    await expect('%1', 'VISUAL · 1');
    await send('%1', 'c');
    await expect('%1', 'Copied reply via tmux');
    assert.equal(await tm('save-buffer', '-'), fullReply);
    await send('%1', 'q', 'q', 'q');
    await expect('%1', 'scrollback-row-79');
    await send('%1', 'F3', 'F2', '/exit', 'Enter');
    for (let i = 0; i < 50 && (await tm('list-panes', '-a', '-F', '#{pane_id}')).split('\n').includes('%1'); i++)
      await delay(50);
    assert.ok(!(await tm('list-panes', '-a', '-F', '#{pane_id}')).split('\n').includes('%1'));
    const window = async () =>
      (await tm('display-message', '-p', '-t', shell, '#{window_name}|#{automatic-rename}')).trim();
    const checkTitle = async (pattern) => {
      for (let i = 0; i < 60; i++) {
        if (pattern.test(await window())) return;
        await delay(50);
      }
      assert.match(await window(), pattern);
    };
    const launch = async () => {
      await send(shell, 'node "$PUA_ENTRY" --agent ' + agent.id, 'Enter');
      await checkTitle(/Test Echo.*\|0$/);
    };
    await launch();
    await send(shell, 'Tab', '/exit', 'Enter');
    await checkTitle(/^sh\|1$/);
    assert.equal(await tm('show-options', '-wqv', '-t', shell, 'automatic-rename'), '');
    await tm('rename-window', '-t', shell, 'Lab #1:终端');
    await launch();
    await send(shell, 'Tab', 'C-c');
    await checkTitle(/^Lab #1:终端\|0$/);
    await launch();
    await tm('rename-window', '-t', shell, 'My new name');
    await send(shell, 'C-d');
    for (let i = 0; i < 60 && (await tm('show-options', '-wqv', '-t', shell, '@pua-original')); i++) await delay(50);
    assert.equal(await tm('show-options', '-wqv', '-t', shell, '@pua-original'), '');
    assert.equal(await window(), 'My new name|0');
    const { live } = await rpc({ op: 'list' });
    assert.ok(live.some((s) => s.backendId === agent.id && s.cwd === workspace));
    assert.equal(live.length, 2);
    const first = live.find(s => s.title === 'first-chat');
    await send(shell, 'node "$PUA_ENTRY" attach ' + first.key, 'Enter');
    await expect(shell, 'echo 第一轮');
    await send(shell, 'draft-kept');
    await expect(shell, 'draft-kept');
    await writeFile(join(home, 'restarted'), '');
    const restart = await callHost(host, '/pua/v1/agent-host', {
      method: 'POST', body: JSON.stringify({ action: 'restart' }),
    });
    assert.equal(restart.status, 200);
    await expect(shell, 'restored ' + first.sessionId);
    assert.match(await screen(shell), /draft-kept/);
    assert.doesNotMatch(await screen(shell), /Cannot connect|Reconnecting|to reconnect/);
    await send(shell, 'C-u', 'after-restart', 'Enter');
    await expect(shell, 'echo after-restart');
    await tm('kill-server');
  },
);

test('startup diagnostics stay accessible in Info and Doctor without hiding runtime failures', async () => {
  const app = new App(() => {});
  app.link = { alias: 'lab' };
  app.agent = 'codex';
  app.caps = {};
  app.call = async () => ({});
  app.ui.view = (_, content) => content;
  const drift = { type: 'notice', level: 'warning', key: 'codex-drift', text: 'codex 1 is not validated with PUA (tested versions: 2). Continuing.' };
  const ignored = {
    type: 'notice',
    level: 'warning',
    key: 'warning:1',
    text: 'Codex is ignoring 2 unrecognized configuration settings. Check for typos.',
  };
  app.log.apply({
    events: new HarnessRegistry([]).normalize(app.agent, [
      drift,
      ignored,
      drift,
      { type: 'user.message', text: 'Keep dsh-tui in user content' },
      { type: 'notice', level: 'warning', key: 'warning:2', text: 'Workspace permissions changed' },
      { type: 'notice', level: 'warning', key: 'retry:3', text: 'Reconnecting' },
      { type: 'notice', level: 'error', key: 'codex-connection', text: 'Connection failed' },
    ]),
  });
  assert.deepEqual(
    app.log.rows.map((r) => r.text),
    ['Keep dsh-tui in user content', 'Workspace permissions changed', 'Reconnecting', 'Connection failed'],
  );
  assert.deepEqual((await command(app, 'doctor')).diagnostics, ['codex 1 is not validated with PUA (tested versions: 2). Continuing.', ignored.text]);
  const info = await command(app, 'status');
  assert.match(info, /Diagnostics/);
  assert.match(info, /unrecognized configuration settings/);
  assert.doesNotMatch(info, /dsh-tui/i);
});

function terminalMenu(choices, call) {
  const app = new App(() => {});
  app.link = { alias: 'host', call };
  app.key = 'active';
  app.agent = 'codex';
  app.session = 'a';
  app.recent = [{ key: app.key, sessionId: app.session, backendId: app.agent }];
  app.ui.choose = async (title, rows) => {
    const value = choices.shift();
    const row = rows.find((item) => item.value === value || item.label === value);
    assert.ok(row, title + ' missing ' + value);
    return row.value;
  };
  app.ui.confirm = async () => {};
  return app;
}

test('slash suggestions keep their source separate from syntax and hints', () => {
  const app = terminalMenu([], async () => {});
  app.caps = { commands: [
    { name: 'diff', invocation: 'agent:diff', description: 'Latest diff' },
    { name: 'pua/rewind', source: 'pua', panel: 'form', description: 'Choose a message' },
    { name: 'btw', execution: 'host', description: 'Ask a question' },
  ] };
  let rows;
  app.ui.send = frame => { if (frame.commands) rows = frame.commands; };
  app.header();
  assert.deepEqual(rows.find(([n]) => n === 'pua:diff'), ['pua:diff', 'Inspect changes', 'pua']);
  assert.deepEqual(rows.find(([n]) => n === 'agent:diff'), ['agent:diff', 'Latest diff', 'codex']);
  assert.deepEqual(rows.find(([n]) => n === 'pua/rewind'), ['pua/rewind', 'Choose a message', 'pua']);
  assert.deepEqual(rows.find(([n]) => n === 'btw'), ['btw', 'Ask a question', 'codex']);
});

test('F2 groups global actions by purpose and leaves host controls on the sidebar', async () => {
  const app = terminalMenu(['windows', 'open', 'maintenance', 'doctor', 'help'], async () => {});
  const choose = app.ui.choose;
  app.ui.choose = (title, rows) => {
    if (title === 'PUA') assert.deepEqual(rows.map(r => r.value),
      ['agents', 'channel', 'mcp', 'profile', 'windows', 'settings', 'maintenance', 'help', 'exit']);
    if (title === 'Windows') assert.deepEqual(rows.map(r => r.value), ['open', 'layout', 'restore', 'titles']);
    if (title === 'Maintenance') assert.deepEqual(rows.map(r => r.value), ['doctor', 'update']);
    return choose(title, rows);
  };
  assert.equal(await navigation(app.ui, commands), 'open');
  assert.equal(await navigation(app.ui, commands), 'doctor');
  assert.equal(await navigation(app.ui, commands), 'help');
});

test('F2 discovers Agent commands and uploads local files through the selected remote session', async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'pua-files-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const file = join(dir, 'local note.txt');
  const bytes = Buffer.alloc(2 * 1024 * 1024 + 1, 12);
  await writeFile(file, bytes);
  const chunks = [],
    drafts = [];
  const app = terminalMenu(['more', 'native', 'status', 'more', 'upload'], async (m) => {
    assert.equal(m.key, 'active');
    if (m.op === 'commands') return { commands: [{ name: 'status', invocation: 'agent:status', description: 'Agent status' }, { name: '$status' }] };
    assert.equal(m.op, 'put-file');
    assert.equal(m.name, 'local note.txt');
    assert.equal(m.upload, chunks.length ? 'chunk-id' : undefined);
    chunks.push(Buffer.from(m.data, 'base64'));
    return m.more ? { upload: 'chunk-id' } : { path: '/work/.pua/uploads/local note-2.txt' };
  });
  app.caps = {};
  app.cwd = '/work';
  const choose = app.ui.choose;
  app.ui.choose = (title, rows) => {
    if (title === 'Agent commands') assert.deepEqual(rows.map(row => row.label), ['status']);
    return choose(title, rows);
  };
  let suggestions;
  app.ui.send = ({ insert, commands }) => {
    if (commands) suggestions = new Map(commands);
    if (insert) drafts.push(insert);
  };
  app.ui.prompt = async () => file;
  await sessionOptions(app, app.target);
  app.ui.confirm = async (title) => assert.match(title, /host/);
  await sessionOptions(app, app.target);
  assert.equal(chunks.length, 2);
  assert.deepEqual(Buffer.concat(chunks), bytes);
  assert.ok(suggestions.has('$status'));
  assert.deepEqual(drafts, ['/agent:status ', '@"/work/.pua/uploads/local note-2.txt" ']);
});

test('F2 controls the current session MCP server, goal and worker by unique identifier', async () => {
  const calls = [];
  const app = terminalMenu(
    ['more', 'servers', 'docs', 'disable', 'Build', 'stop'],
    async (request) => {
      calls.push(request);
      if (request.op === 'inventory') return { mcpServers: [{ name: 'docs' }] };
    },
  );
  app.caps = { inventory: true, goals: true, goalActions: ['set'], tasks: true, mcpToggle: true };
  app.log.workers.set('background', { taskId: 'job-1', description: 'Build', status: 'running' });
  app.ui.prompt = async () => '1500';
  await sessionOptions(app, app.target);
  await command(app, 'goal', 'Review');
  await command(app, 'workers');
  assert.deepEqual(calls, [
    { op: 'inventory', key: 'active' },
    { op: 'mcp-toggle', key: 'active', server: 'docs', enabled: false },
    { op: 'goal', key: 'active', action: 'set', objective: 'Review' },
    { op: 'task-stop', key: 'active', taskId: 'job-1' },
  ]);
});


test('F2 switches MCP pages without closing the overlay and goes back one level without saving', async () => {
  const frames = [];
  const app = new App((frame) => frames.push(frame));
  app.header = () => {};
  app.agents = [{ id: 'codex', label: 'Codex', installed: true }];
  const loading = Promise.withResolvers();
  const servers = [{ name: 'peers', source: 'builtin', available: true, agents: [], shared: false }];
  const calls = [];
  app.call = async (op, data) => {
    calls.push({ op, ...data });
    if (op === 'mcp-access' && calls.length === 1) await loading.promise;
    if (op === 'runtime' && data.runtime.action === 'mcp-import') return {found: [], sources: []};
    return { servers };
  };
  const run = app.input({ action: 'quick', name: 'menu' });
  const current = () => frames.at(-1).menu;
  async function select(label) {
    const { id, rows } = current();
    const index = rows.findIndex((row) => row.label.trim() === label);
    assert.notEqual(index, -1, label);
    await app.input({ id, index });
    await delay(0);
  }
  await select('  MCP');
  await select('Servers and agent access');
  assert.equal(current()?.title, 'Connectors and MCP');
  loading.resolve();
  await delay(0);
  await select('peers');
  await select('Shared process');
  assert.equal(current().rows[1].label, '✓ Shared process');
  assert.equal(current().selected, 1);
  await select('✓ Shared process');
  assert.equal(current().selected, 1);
  assert.equal(current().rows[1].label.trim(), 'Shared process');
  for (const [title, selected] of [
    ['Servers and agent access', 0],
    ['Connectors and MCP', 0],
    ['PUA', 2],
  ]) {
    await app.input({ id: current().id, cancel: true });
    await delay(0);
    assert.equal(current()?.title, title);
    assert.equal(current().selected, selected);
  }
  assert.ok(frames.every((f) => f.menu));
  const id = current().id;
  await app.input({ id, cancel: true });
  await run;
  assert.deepEqual(frames.at(-1), { dismiss: id });
  assert.deepEqual(
    calls.map((m) => m.op),
    ['mcp-access', 'runtime', 'mcp-access'],
  );
});

test('resume marks the selected session and opens a single subscription without a live lookup', async () => {
  for (const result of ['success', 'closed', 'failure']) {
    const frames = [];
    const app = new App((frame) => frames.push(frame));
    const lookup = Promise.withResolvers();
    const watched = Promise.withResolvers();
    app.agents = [{ id: 'codex', label: 'Codex', installed: true }];
    app.agent = 'codex';
    app.link = {
      alias: 'test',
      call: async (m, receive) => {
        assert.equal(m.op, 'open');
        assert.equal(m.target.sessionId, 'b');
        assert.equal(m.deferCatalog, true);
        await lookup.promise;
        watched.resolve(receive);
        return new Promise(() => {});
      },
    };
    const value = { agent: 'codex', session: 'b' };
    const pending = app.input({ action: 'recent', value });
    assert.equal(frames[0].resuming.session, 'b');
    if (result === 'failure') lookup.reject(Error('resume failed'));
    else {
      lookup.resolve({ live: [] });
      const receive = await watched.promise;
      assert.equal(frames.filter((f) => 'resuming' in f).length, 1);
      receive(
        result === 'closed'
          ? { op: 'closed' }
          : { key: 'codex/b', backendId: 'codex', sessionId: 'b', status: 'idle', title: 'Second' },
      );
    }
    await pending;
    assert.equal(frames.findLast((f) => 'resuming' in f).resuming, null);
    if (result === 'success') assert.equal(app.key, 'codex/b');
    else assert.ok(frames.some((f) => f.notice?.includes(result === 'failure' ? 'resume failed' : 'before attach')));
  }
});

test('generic ACP tool titles contribute only identifiers to the activity and live rows', () => {
  const log = new Transcript();
  log.apply({
    events: [
      {
        type: 'tool.call',
        name: 'other',
        callId: 'a',
        presentation: { title: 'bash (command)' },
        argsJson: '{"command":"sample"}',
      },
    ],
  });
  assert.equal(log.metrics.summary().tool, 'bash');
  log.apply({ events: [{ type: 'tool.output', callId: 'a', text: 'line' }] });
  assert.equal(log.rows[0].name, 'bash');
  assert.equal(log.rows[0].shell, true);
  log.apply({ events: [{ type: 'tool.result', callId: 'a' }] });
  assert.equal(log.rows[0].name, 'bash');
  assert.equal(log.rows[0].done, true);
});

test('F2 gets an immediate prompt then the backend title on the same screen', async () => {
  const frames = [];
  const app = new App((f) => frames.push(f));
  app.agent = 'dsh';
  app.key = 'dsh/t';
  app.session = 't';
  app.sidebarVisible = true;
  const row = { key: app.key, backendId: app.agent, sessionId: 't', status: 'running' };
  let calls = 0, publish;
  app.link = {
    alias: 'local',
    catalog: [],
    call: async (m, listener) => {
      if (m.op === 'list')
        return { live: [{ ...row }], backends: [{ id: app.agent, label: 'DSH', installed: true, resumable: true }] };
      assert.deepEqual(m, { op: 'catalog-watch', backend: app.agent });
      publish = listener;
      calls++;
      publish({ sessions: [{ id: 't', title: 'First message' }] });
    },
  };
  app.live = [row];
  app.log.apply({ events: [{ type: 'user.message', text: 'First\nmessage' }] });
  app.showRecent();
  const lastTitle = () => frames.findLast((f) => f.recent).recent.at(-1).title;
  assert.equal(lastTitle(), 'First message');
  await app.refresh();
  await app.refresh();
  assert.equal(calls, 1);
  row.status = 'idle';
  publish({ sessions: [{ id: 't', title: 'Saved title' }] });
  await app.refresh();
  assert.equal(lastTitle(), 'Saved title');
  assert.equal(calls, 1);
});

test('slow actions get a spinner and never leave it on a waiting menu', async () => {
  const frames = [];
  const app = new App((f) => frames.push(f));
  await app.run(async () => {
    await delay(240);
    assert.equal(frames.at(-1).pending, true);
    const answer = app.ui.ask({ title: 'Confirm', rows: [] });
    assert.equal(frames.at(-2).pending, false);
    await app.input({ id: app.ui.active.id });
    await answer;
    await delay(240);
    assert.equal(frames.at(-1).pending, true);
  });
  assert.equal(frames.at(-2).pending, false);
});

test('Codex and Antigravity render the Host allowance without polling on every client', t => {
  t.mock.timers.enable({ apis: ['Date'], now: 1000 });
  const app = new App(() => {});
  app.key = 'chat';
  app.link = { alias: 'box', call: () => assert.fail('unexpected usage request') };
  app.log.weekly = { left: 42, resetsAt: 999999 };
  for (const id of ['codex', 'agy']) {
    app.agent = id;
    app.agents = [{ id }];
    t.mock.timers.tick(31000);
    assert.equal(weeklyLimit(app).left, 42);
  }
});

test('weekly allowance uses only the seven-day window and expires without inventing a new balance', () => {
  const app = new App(() => {});
  const heads = [];
  app.ui.send = ({ head }) => heads.push(head);
  app.link = { alias: 'box' };
  app.agent = 'codex';
  app.key = 'chat';
  const limits = (windows) => {
    app.log.apply({ events: [{ type: 'rate-limit', info: { windows } }] });
    app.header();
    return heads.at(-1).weekly;
  };
  assert.equal(limits([{ name: 'five_hour', utilization: 0.1 }]), undefined);
  const resetsAt = Date.now() + 3600000;
  assert.deepEqual(
    limits([
      { name: 'five_hour', utilization: 0.1 },
      { name: 'seven_day', utilization: 0.38, resetsAt },
    ]),
    { left: 62, resetsAt },
  );
  assert.equal(limits([{ name: 'seven_day', utilization: 1, resetsAt }]).left, 0);
  assert.equal(limits([{ name: 'seven_day', utilization: 1, resetsAt: Date.now() - 1 }]), undefined);
});

test('slash images survive refusal and open the native panel without leaving an outbox row', async () => {
  const frames = [], calls = [];
  const app = new App(v => frames.push(v));
  app.link = { alias:'box', call:async request => { calls.push(request); return {closed:true}; } };
  app.agent = 'codex';
  app.caps = { images:imageLimits() };
  app.key = 'chat';
  app.addImage('one',Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=','base64'));
  const imageIds = [frames[0].attachImage.id];
  app.call = async (op, {input}) => {
    assert.equal(op, 'submit');
    assert.equal(input.images.length, 1);
    return input.text === '/model' ? {accepted:false,reason:'Text only'} :
      {accepted:true,command:true,panel:{command:'btw',ticket:'t'}};
  };
  await app.input({ticket:1,text:'/model',imageIds});
  assert.ok(frames.some(f => f.rejected === 1));
  assert.equal(app.images.get(app.id).length, 1);
  await app.input({ticket:2,text:'/btw inspect',imageIds});
  assert.ok(frames.some(f => f.accepted === 2));
  assert.equal(calls[0].command, 'btw');
  assert.equal(app.log.outbox.size, 0);
  assert.ok(!app.images.get(app.id)?.length);
});

test('deleting or reordering image marks changes the actual submit payload', async () => {
  const frames = [];
  const app = new App((v) => frames.push(v));
  app.link = { alias: 'box' };
  app.agent = 'codex';
  app.caps = { images:imageLimits() };
  app.key = 'chat';
  const bytes = Buffer.from(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    'base64',
  );
  for (const name of ['one', 'two', 'three']) app.addImage(name, bytes);
  const ids = frames.map((f) => f.attachImage.id);
  await app.input({ action: 'removeImages', draft: app.id, ids: [ids[1]] });
  assert.deepEqual(
    app.images.get(app.id).map((img) => img.name),
    ['one', 'three'],
  );
  let payload;
  app.call = async (op, { input }) => {
    payload = input;
    return { accepted: true };
  };
  await app.input({ ticket: 1, text: '看图', imageIds: [ids[2], ids[0]], imageOffsets: [0, 3] });
  assert.equal(payload.text, '看图');
  const marks = [[0, 3], [3, 1]];
  assert.deepEqual(payload.images.map(img => img.mark), marks);
  const sent = { kind: 'user', text: '看图', imageMarks: marks };
  assert.deepEqual(app.log.outbox.get(payload.clientMessageId), sent);
  const event = { type: 'user.message', id: payload.clientMessageId, text: '看图', images: [{}, {}] };
  app.log.apply({ events: [event] });
  assert.deepEqual(app.log.rows, [sent]);
  assert.equal(app.log.outbox.size, 0);
  const replay = new Transcript();
  replay.apply({ events: [{ ...event, imageMarks: marks }, event] });
  assert.deepEqual(replay.rows, [sent, { ...sent, imageMarks: [[6, 1], [6, 2]] }]);
  assert.deepEqual(
    payload.images.map((img) => img.name),
    ['three', 'one'],
  );
  assert.equal(payload.images[0].id, undefined);
  assert.equal(app.images.has(app.id), false);
});

test('TUI fits images before submit and retains originals on rejection', { skip: !renderer }, async () => {
  const app = new App(() => {}, 'test', renderer);
  app.link = { alias: 'box' };
  app.key = 'codex/test';
  app.agent = 'codex';
  const limits = {
    mediaTypes: ['image/png', 'image/jpeg'],
    maxImageBytes: 1024,
    maxMessageImageBytes: 2048,
    maxImageDimension: 2,
    maxImagePixels: 4,
    maxImagesPerMessage: 25,
  };
  app.caps = { images: limits };
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==', 'base64');
  app.addImage('wide.png', png);
  let delivery;
  app.call = async (_, { input }) => {
    delivery = decodeImages(input.images, limits);
    return { accepted: false, reason: 'Retry' };
  };
  await assert.rejects(app.send('look', false, [1]), /Retry/);
  assert.equal(delivery[0].height, 2);
  assert.equal(app.images.get(app.id)[0].base64, png.toString('base64'));
});

test('Antigravity reads official weekly usage from the selected host once, including zero', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'pua-agy-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const resetsAt = Date.now() + 3600000;
  const executablePath = join(dir, 'agy');
  const buckets = [
    { window: 'daily', remaining_fraction: 0.6 },
    { window: 'weekly', remaining_fraction: 0, reset_time: new Date(resetsAt).toISOString() },
  ];
  const result = { status: 'SUCCESS', command: { data: { groups: [{ name: 'Gemini', buckets }] } } };
  await writeFile(executablePath, `#!/bin/sh
test "$*" = "usage --json" || exit 1
echo read >> "$0.calls"
cat >/dev/null
echo '${JSON.stringify(result)}'
`, { mode: 0o700 });
  const backend = { id: 'agy', label: 'Antigravity', executablePath, features: { supportsUsage: true } };
  const hub = { list: async () => [backend], backendUsage: async (id, detail) => {
    assert.equal(id, backend.id);
    return { allowances: await agyUsage(hub, detail === 'full') };
  }};
  const actions = createAgentCommands(hub);
  const heads = [];
  const app = new App(({ head }) => { if (head) heads.push(head); });
  let requests = 0;
  app.agent = backend.id;
  app.agents = [backend];
  app.link = { alias: 'lab', call: async request => {
    requests++;
    assert.equal(request.op, 'harness-usage');
    return actions[request.op](request);
  }};
  app.header();
  app.header();
  app.ui.view = (_, data) => data;
  const usage = await command(app, 'usage');
  assert.equal(requests, 1);
  assert.equal(usage.allowances[0].remaining, '60%');
  assert.equal(usage.allowances[1].remaining, '0%');
  assert.equal(heads.at(-1).weekly.left, 0);
  assert.equal(heads.at(-1).weekly.resetsAt, resetsAt);
  const other = createAgentCommands(hub);
  await other['harness-usage']({ backend: backend.id });
  assert.equal(await readFile(executablePath + '.calls', 'utf8'), 'read\n');
  await Promise.all([actions['harness-usage']({ backend: backend.id, detail: 'full' }), other['harness-usage']({ backend: backend.id, detail: 'full' })]);
  assert.equal(await readFile(executablePath + '.calls', 'utf8'), 'read\nread\n');
  backend.activeChannel = { name: 'custom' };
  app.header();
  assert.equal(heads.at(-1).weekly, undefined);
  await assert.rejects(actions['harness-usage']({ backend: backend.id }), /official sign-in/);
  delete backend.activeChannel;
  backend.apiKey = true;
  await assert.rejects(actions['harness-usage']({ backend: backend.id }), /official sign-in/);
  assert.equal(requests, 1);
});

test('F2 name ordering preserves pins and sorts duplicate titles by session ID', () => {
  const frames = [];
  const app = new App(frame => frames.push(frame));
  app.link = { alias: 'lab', catalog: ['Zulu', 'alpha ', ' Alpha', 'Beta', 'Z pinned'].map((title, i) =>
    ({ title, backendId: 'codex', sessionId: String(i), updatedAt: i + 1, pinned: i === 4 })) };
  app.agent = 'codex';
  app.live = [];
  const order = sessionOrder => {
    app.settings.sessionOrder = sessionOrder;
    app.showRecent();
    return frames.at(-1).recent.filter(r => r.value.session).map(r => r.value.session);
  };
  assert.deepEqual(order('name'), ['4', '1', '2', '3', '0']);
  assert.deepEqual(order('recent'), ['4', '3', '2', '1', '0']);
});

test('Markdown previews read images on the selected host and discard stale replies', async () => {
  const frames = [], calls = [];
  const app = new App(frame => frames.push(frame));
  app.cwd = '/workspace';
  app.links.set('', { call: async () => ({ settings: { mode: 'direct' } }) });
  const key = app.key = 'peer/sample';
  app.link = { alias: 'lab', call: async task => {
    calls.push(task);
    if (task.path.endsWith('late.png')) app.key = 'other';
    return { data: 'YWJj', version: 'v1', bytes: 3, eof: true };
  } };
  const load = url => app.input({ action: 'markdownImage', request: 17, draft: app.id, url });
  await load('images/a%20b.png?ver=3');
  await load('file:///workspace/preview.png');
  await load('data:image/png;base64,YWJj');
  assert.deepEqual(calls, ['/workspace/images/a b.png', '/workspace/preview.png'].map(path => ({ op: 'workspace', key, path, action: 'bytes', offset: 0, length: 262144, measure: true })));
  assert.deepEqual(frames.map(f => f.markdownImage.base64), ['YWJj', 'YWJj', 'YWJj']);
  for (const url of ['http://127.0.0.1/img', 'http://[::1]/', 'http://169.254.169.254/img', 'ftp://server/image']) {
    await load(url);
    assert.equal(frames.at(-1).markdownImage.error, 'denied');
  }
  await load('late.png');
  assert.equal(frames.length, 7);
});

test('sandbox previews read versioned chunks from the session workspace', async () => {
  const frames = [], calls = [];
  const app = new App(frame => frames.push(frame));
  const key = app.key = 'codex/sample';
  const url = 'sandbox:/mnt/data/chart.png';
  let changed = false;
  app.link = { alias: 'lab', call: async task => {
    calls.push(task);
    return { data: task.offset ? 'Yw==' : 'YWI=', version: task.offset && changed ? 'new' : 'v1', bytes: 3, eof: !!task.offset };
  } };
  const load = () => app.input({ action: 'markdownImage', request: 11, draft: app.id, url });
  await load();
  assert.deepEqual(calls, [0, 2].map(offset => ({ op: 'workspace', key, path: url, action: 'bytes', offset, length: 262144, ...(!offset && { measure: true }) })));
  assert.equal(frames.at(-1).markdownImage.base64, 'YWJj');
  changed = true;
  await load();
  assert.equal(frames.at(-1).markdownImage.base64, undefined);
});

test('a resume preview is provisional, including when the Host replies late or rejects the open', async () => {
  for (const order of ['early', 'late', 'failed']) {
    const frames = [], requests = [];
    const app = new App(frame => frames.push(frame));
    app.agents = [{ id: 'peer', label: 'Peer', features: { supportsPreviewBeforeWake: true } }];
    app.agent = 'peer';
    const preview = Promise.withResolvers(), watch = Promise.withResolvers(), catalog = Promise.withResolvers();
    let receive;
    app.link = {
      alias: 'lab',
      async call(request, onFrame) {
        requests.push(request.op);
        if (request.op === 'preview') return preview.promise;
        if (request.op === 'capabilities') return catalog.promise;
        if (request.op === 'catalog-watch') return;
        assert.equal(request.op, 'open');
        receive = onFrame;
        return watch.promise;
      },
    };
    const events = text => [{ type: 'user.message', id: 'u', text }];
    app.log.apply({ events: events('original') });
    const opening = app.open({ session: 'b', agent: 'peer' });
    assert.deepEqual(requests, ['preview', 'open']);
    const displayed = () => frames.findLast(f => f.rows)?.rows.map(row => row.text);
    if (order !== 'late') {
      preview.resolve({ events: events('preview') });
      await delay(0);
      assert.deepEqual(displayed(), ['preview']);
      assert.equal(app.log.firstPrompt, 'original');
    }
    if (order === 'failed') {
      watch.reject(Error('open failed'));
      await assert.rejects(opening, /open failed/);
      assert.deepEqual(displayed(), ['original']);
      continue;
    }
    receive({ key: 'peer/b', backendId: 'peer', sessionId: 'b', events: events('live'),
      capabilities: { catalogPending: true, commands: [] } });
    await opening;
    assert.ok(requests.includes('capabilities'));
    preview.resolve({ events: events('late') });
    receive({ events: [{ type: 'commands.changed', commands: [{ name: 'new' }] }] });
    catalog.resolve({ commands: [{ name: 'old' }], models: { current: 'm' } });
    await delay(0);
    assert.deepEqual(displayed(), ['live']);
    assert.equal(app.caps.models.current, 'm');
    assert.equal(app.caps.commands[0].name, 'new');
  }
});

test('session options send typed values to the selected key and refresh clears withdrawn controls', async () => {
  const field = { id: 'flag', label: 'Enable', type: 'boolean', current: true };
  const sent = [];
  const app = terminalMenu([field, false], async request => { sent.push(request); });
  app.caps = { configuration: [field], commands: [] };
  await command(app, 'configure');
  assert.deepEqual(sent, [{ op: 'configure', key: 'active', option: 'flag', value: false }]);
  app.header = () => {};
  const older = Promise.withResolvers();
  const latest = Promise.withResolvers();
  app.link.call = () => older.promise;
  const loading = app.refreshCapabilities();
  app.link.call = () => latest.promise;
  const refreshing = app.refreshCapabilities();
  app.caps.commands = [{ name: 'usage' }];
  latest.resolve({ commands: [], configuration: [] });
  await refreshing;
  older.resolve({ commands: [], configuration: [field] });
  await loading;
  assert.deepEqual(app.caps.configuration, []);
  assert.equal(app.caps.commands[0].name, 'usage');
});

test('goal controls use supported actions, confirm clear and never turn an unsupported action into an objective', async () => {
  const sent = [];
  const app = terminalMenu(['pause'], async request => { sent.push(request); });
  app.caps = { goalActions: ['set', 'pause', 'resume', 'clear'] };
  app.log.goal = { objective: 'Saved', phase: 'active' };
  app.ui.confirm = async title => sent.push(title);
  await command(app, 'goal', '');
  await command(app, 'goal', 'clear');
  await assert.rejects(command(app, 'goal', 'next not-supported'), /unavailable/);
  assert.deepEqual(sent, [{ op: 'goal', key: 'active', action: 'pause' }, 'Clear goal?',
    { op: 'goal', key: 'active', action: 'clear' }]);
});
