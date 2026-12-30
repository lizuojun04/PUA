import assert from 'node:assert/strict';
import { test } from 'node:test';
import { App } from '../agent-host/lib/tui/app.js';
import { sessionOptions } from '../agent-host/lib/tui/session-options.js';

function fixture() {
  const sent = [],
    calls = [],
    opened = [];
  const app = new App((frame) => sent.push(frame));
  app.agent = 'codex';
  app.agents = ['codex', 'agy'].map((id) => ({ id, label: id, installed: true }));
  app.key = 'codex/a';
  app.session = 'a';
  app.log.apply({ events: [{ type: 'user.message', text: 'foreground' }] });
  const row = { actions:['rename','fork','archived','delete'], backendId: 'codex', sessionId: 'b', cwd: '/chosen', title: 'Chosen' };
  app.live = [
    { ...row, key: 'codex/b', instanceId: 'idle-instance', status: 'idle' },
    { backendId: 'codex', sessionId: 'a', key: 'codex/a', title: 'Open', status: 'running', lastActive: 5 },
  ];
  app.link = {
    alias: 'lab',
    catalog: [
      { ...row, pinned: true },
      { ...row, sessionId: 'c', title: 'Sleeping' },
    ],
    async call(request) {
      calls.push(request);
      switch (request.op) {
        case 'attach':
          return { cwd: '/chosen', events: [{ type: 'user.message', text: 'selected' }] };
        case 'handoff':
          return {};
        case 'organize':
          return request.action === 'delete' ? { deleted: true } : { id: 'branch' };
        default:
          throw Error(request.op);
      }
    },
  };
  app.open = async (target) => opened.push(target);
  app.showRecent();
  const rows = sent.at(-1).recent.filter((r) => r.value.session);
  return { app, sent, calls, opened, rows, target: rows[0].value };
}

test('deleting a saved conversation does not open it or load its transcript', async () => {
  const { app, sent, calls, opened, rows } = fixture();
  const answers = ['delete', true];
  app.ui.choose = async () => answers.shift();
  await sessionOptions(app, rows.find(row => row.value.session === 'c').value);
  assert.deepEqual(calls, [{op: 'organize', backend: 'codex', sessionId: 'c', action: 'delete'}]);
  assert.deepEqual(opened, []);
  assert.ok(sent.some(frame => frame.pending && frame.label === 'Deleting conversation…'));
  assert.equal(app.key, 'codex/a');
  assert.equal(app.recent.some(s => s.sessionId === 'c'), false);
});

test('live status, catalog pin and sleeping sessions coexist in F2', () => {
  const { rows } = fixture();
  assert.deepEqual(
    rows.map((r) => [r.title, r.pinned, r.status]),
    [
      ['Chosen', true, 'active'],
      ['Open', false, 'running'],
      ['Sleeping', false, 'idle'],
    ],
  );
});

test('F2 settings change the selected live session without attaching or changing the open chat', async () => {
  const { app, target, calls, opened } = fixture();
  app.caps = { models: { current: 'original' } };
  app.log.metrics.effort = 'low';
  const draft = app.id;
  const caps = {
    modes: { current: 'auto', options: [{ id: 'auto' }, { id: 'read-only' }] },
    models: { current: 'one', options: [{ id: 'one' }, { id: 'two' }] },
    effort: { current: 'low', levels: [{ id: 'low' }, { id: 'high' }] },
  };
  app.link.call = async request => {
    calls.push(request);
    assert.equal(request.key, 'codex/b');
    if (request.op === 'capabilities') return caps;
  };
  const choices = ['model', 'two', 'model', null, 'high', 'permissions', 'read-only'];
  app.ui.choose = async (title, options) => {
    const next = choices.shift();
    assert.ok(options.some(row => row.value === next), title);
    return next;
  };
  for (let i = 0; i < 3; i++) await sessionOptions(app, target);
  assert.deepEqual(calls.filter(c => c.op !== 'capabilities'), [
    { op: 'model', key: 'codex/b', model: 'two' },
    { op: 'effort', key: 'codex/b', effort: 'high' },
    { op: 'mode', key: 'codex/b', mode: 'read-only' },
  ]);
  assert.equal(app.id, draft);
  assert.equal(app.modelName, 'original');
  assert.equal(app.effortName, 'low');
  assert.deepEqual(opened, []);
});

test('More searches the selected transcript and keeps prompt actions behind a switch confirmation', async () => {
  const { app, target, calls, opened } = fixture();
  const choices = ['more', 'search', 'more', 'upload'];
  app.ui.choose = async (_, options) => {
    const next = choices.shift();
    assert.ok(options.some(row => row.value === next));
    return next;
  };
  app.ui.prompt = async () => 'SELECTED';
  let result;
  app.ui.view = async (_, text) => { result = text; };
  await sessionOptions(app, target);
  assert.match(result, /selected/);
  assert.doesNotMatch(result, /foreground/);
  assert.deepEqual(calls, [{ op: 'attach', key: 'codex/b' }]);
  app.ui.confirm = async (_, detail) => {
    assert.match(detail, /Chosen/);
    throw Error('declined');
  };
  await assert.rejects(sessionOptions(app, target), /declined/);
  assert.deepEqual(opened, []);
  assert.equal(app.key, 'codex/a');
});

test('F2 only resumes an unloaded target after confirmation and never applies settings to the foreground', async () => {
  const { app, rows, calls, opened } = fixture();
  const target = rows[2].value;
  let accepted = false;
  app.ui.confirm = async (title, detail) => {
    assert.match(title, /background/);
    assert.equal(detail, 'Sleeping');
    if (!accepted) throw Error('declined');
  };
  const choices = ['permissions', 'permissions', 'plan'];
  app.ui.choose = async () => choices.shift();
  app.link.call = async request => {
    calls.push(request);
    if (request.op === 'open') return { key: 'codex/c' };
    if (request.op === 'capabilities') return { modes: { current: 'auto', options: [{ id: 'plan' }] } };
  };
  await assert.rejects(sessionOptions(app, target), /declined/);
  assert.deepEqual(calls, []);
  accepted = true;
  await sessionOptions(app, target);
  assert.equal(calls[0].target.sessionId, 'c');
  assert.deepEqual(calls[2], { op: 'mode', key: 'codex/c', mode: 'plan' });
  assert.equal(app.key, 'codex/a');
  assert.deepEqual(opened, []);
});

test('F2 fork delegates loading a sleeping source to Host after naming and clears progress on success or failure', async () => {
  for (const failure of [null, 'organize']) {
    const { app, rows, calls, opened, sent } = fixture();
    const call = app.link.call;
    app.link.call = async request => {
      assert.equal(app.ui.pending, true);
      if (request.op === failure) throw Error('Failed to ' + failure);
      return call(request);
    };
    const run = app.input({ action: 'sessionOptions', value: rows[2].value });
    const menu = sent.at(-1).menu;
    await app.input({ id: menu.id, index: menu.rows.findIndex(r => r.label.includes('Fork')) });
    await new Promise(setImmediate);
    const title = sent.at(-1).menu;
    assert.equal(title.value, 'Fork · Sleeping');
    assert.equal(calls.length, 0);
    await app.input({ id: title.id, text: 'Branch' });
    await run;
    assert.deepEqual(sent.filter(f => f.menu).map(f => f.menu.title), ['Sleeping', 'Title']);
    assert.deepEqual(sent.filter(f => 'pending' in f), [{ pending: true, label: 'Forking session…' }, { pending: false }]);
    assert.equal(app.key, 'codex/a');
    assert.deepEqual(app.log.messages(), [{ role: 'user', text: 'foreground' }]);
    if (failure) {
      assert.deepEqual(opened, []);
      assert.deepEqual(sent.filter(f => f.notice).map(f => f.notice), ['Failed to ' + failure]);
    } else {
      assert.deepEqual(calls.map(r => r.op), ['organize']);
      assert.equal(calls[0].sessionId, 'c');
      assert.equal(calls[0].messages, undefined);
      assert.equal(calls[0].value, 'Branch');
      assert.deepEqual(opened.map(t => t.session), ['branch']);
    }
  }
});

test('cancelling the fork title leaves the source asleep', async () => {
  const { app, rows, calls, sent } = fixture();
  app.ui.choose = async () => 'fork';
  app.ui.prompt = async () => '';
  await sessionOptions(app, rows[2].value);
  assert.deepEqual(calls, []);
  assert.ok(!sent.some(f => f.pending));
});

test('fork and handoff read the targeted conversation without taking over the foreground watch', async () => {
  for (const action of ['fork', 'handoff']) {
    const { app, calls, opened, sent, target } = fixture();
    const steps = [action];
    app.ui.ask = async ({ form }) => {
      assert.equal(action, 'handoff');
      assert.equal(form.values.agent, 'agy');
      assert.equal(form.values.cwd, '/chosen');
      return { action: ':save', values: form.values };
    };
    app.ui.choose = async (_, options) => {
      const next = steps.shift();
      assert.ok(options.some((o) => o.value === next));
      return next;
    };
    app.ui.prompt = async () => 'Branch';
    await sessionOptions(app, target);
    assert.equal(app.key, 'codex/a');
    if (action === 'fork') {
      assert.equal(calls[0].op, 'organize');
      assert.equal(calls[0].messages, undefined);
      assert.equal(calls[0].sessionId, 'b');
      assert.deepEqual(opened, [{ agent: 'codex', session: 'branch', cwd: '/chosen' }]);
    } else {
      assert.deepEqual(calls[1], { op: 'handoff', key: 'codex/b' });
      assert.deepEqual(opened, [{ agent: 'agy', cwd: '/chosen' }]);
      assert.match(sent.at(-1).insert, /selected/);
      assert.doesNotMatch(sent.at(-1).insert, /foreground/);
    }
  }
});

test('cancel and rejected deletion preserve the selected row, successful deletion preserves other sessions', async () => {
  const { app, calls, sent, target } = fixture();
  const pending = app.input({ action: 'sessionOptions', value: target });
  const current = () => sent.at(-1).menu;
  const index = current().rows.findIndex((r) => r.label.includes('Delete'));
  assert.notEqual(index, -1);
  await app.input({ id: current().id, index });
  await new Promise(setImmediate);
  assert.equal(current().rows[0].label, 'Cancel');
  await app.input({ id: current().id, index: 0 });
  await new Promise(setImmediate);
  assert.equal(current().title, 'Chosen');
  assert.equal(current().selected, index);
  await app.input({ id: current().id, cancel: true });
  await pending;
  assert.equal(calls.length, 0);
  const select = (answers) => (app.ui.choose = async () => answers.shift());
  const send = app.link.call;
  app.link.call = async () => {
    throw Error('session-active');
  };
  select(['delete', true]);
  await assert.rejects(sessionOptions(app, target), /session-active/);
  assert.equal(app.recent.length, 3);
  app.link.call = send;
  select(['delete', true]);
  await sessionOptions(app, target);
  assert.equal(calls[0].sessionId, 'b');
  assert.deepEqual(
    app.recent.map((s) => s.sessionId),
    ['a', 'c'],
  );
  assert.equal(app.key, 'codex/a');
});

test('typing a prompt echoes before submit completes and only the matching Host id replaces it', async () => {
  const app = new App((frame) => frames.push(frame));
  const frames = [];
  app.link = { alias: 'qh01' };
  app.agent = 'codex';
  app.key = 'codex/1';
  const gate = Promise.withResolvers();
  let id;
  app.call = async (op, { input }) => {
    id = input.clientMessageId;
    return gate.promise;
  };
  const send = app.input({ ticket: 1, text: 'Hello' });
  const head = frames.at(-1).head;
  assert.equal(head.status, 'Sending');
  assert.equal(head.sending[0].text, 'Hello');
  gate.resolve({ accepted: true });
  await send;
  assert.equal(app.log.outbox.size, 1);
  app.log.apply({ events: [{ type: 'user.message', id: 'another-window', text: 'Hello' }] });
  assert.equal(app.log.outbox.size, 1);
  app.log.apply({ events: [{ type: 'user.message', id, text: 'Hello' }] });
  assert.equal(app.log.outbox.size, 0);
  assert.equal(app.log.messages().length, 2);
  app.call = async () => ({ accepted: false, reason: 'queue full' });
  await app.input({ ticket: 2, text: 'Another' });
  assert.equal(app.log.outbox.size, 0);
  assert.ok(frames.some((f) => f.rejected === 2));
});

test('a command receipt and result can arrive in either order, only the sender reveals the result', async () => {
  for (const receiptFirst of [true, false]) {
    const { app } = fixture();
    const mirror = new App(() => {});
    const receipt = Promise.withResolvers();
    let id;
    app.call = async (op, { input }) => {
      assert.equal(op, 'submit');
      id = input.clientMessageId;
      return receipt.promise;
    };
    const sent = app.input({ ticket: 1, text: '/artifact' });
    receipt.resolve({ accepted: true, command: true });
    if (receiptFirst) await sent;
    const events = [
      { type: 'command.started', name: 'artifact', id },
      { type: 'command.result', name: 'artifact', id, text: 'No artifacts in this session.' },
    ];
    if (receiptFirst) app.log.apply({ events: [events.shift()] });
    const [[, result]] = app.log.apply({ events });
    await sent;
    assert.equal(result.reveal, true);
    assert.equal(result.text, '/artifact\n\nNo artifacts in this session.');
    assert.equal(app.log.outbox.size, 0);
    assert.equal(app.log.rows.at(-1).reveal, undefined);
    assert.equal(mirror.log.apply({ events })[0][1].reveal, undefined);
  }
});

test('a queued echo survives the previous turn and disappears when discarded', () => {
  const { log } = new App(() => {});
  log.outbox.set('queued', { kind: 'user', text: 'Question' });
  log.apply({
    events: [
      { type: 'pending.changed', items: [{ id: 'queued' }] },
      { type: 'turn.end', reason: { kind: 'interrupted' } },
    ],
  });
  assert.equal(log.outbox.size, 1);
  assert.equal(log.rows.at(-1).text, 'Stopped');
  log.apply({ events: [{ type: 'pending.changed', items: [], dropped: ['queued'] }] });
  assert.equal(log.outbox.size, 0);
});

test('turn reasons and warnings survive replay without a false Done', () => {
  const { log } = new App(() => {});
  log.apply({
    events: [
      { type: 'turn.start', time: 1000 },
      { type: 'user.message', text: 'Check disk usage' },
      { type: 'notice', level: 'warning', key: 'retry:1', text: 'Retry 1' },
      { type: 'notice', level: 'warning', key: 'retry:1', text: 'Retry 2' },
      { type: 'turn.end', time: 3000, reason: { kind: 'error', message: 'workspace routing discovery timed out' } },
    ],
  });
  assert.equal(log.failed, true);
  assert.deepEqual(
    log.rows.map((r) => r.text),
    ['Check disk usage', 'Retry 2', 'Failed · workspace routing discovery timed out'],
  );
  for (const [reason, pattern] of [
    [{ kind: 'blocked', detail: 'quota' }, /quota/],
    [{ kind: 'completed' }, /without an assistant reply/],
    [{ kind: 'other', label: 'max-tokens' }, /max-tokens/],
  ]) {
    log.apply({ events: [{ type: 'turn.start' }, { type: 'turn.end', reason }] });
    assert.match(log.rows.at(-1).text, pattern);
  }
});

test('inline details use replayed Host metrics and count tokens only once', () => {
  const { log } = new App(() => {});
  const usage = { input: 16, output: 4, cacheRead: 8 };
  log.apply({
    events: [
      { type: 'session.ready', backendVersion: '1.0', permissionMode: 'default' },
      { type: 'turn.start', time: 1000 },
      { type: 'step.start' },
      { type: 'tool.call', name: 'Edit', callId: '1' },
    ],
  });
  assert.equal(log.metrics.summary().tool, 'Edit');
  log.apply({
    events: [
      { type: 'tool.result', callId: '1', presentation: { diffs: [{ path: 'file' }, { path: 'file' }] } },
      { type: 'assistant.message', text: 'Ready', usage },
      { type: 'usage', usage },
      { type: 'turn.end', time: 2300, reason: { kind: 'completed' }, usage },
      { type: 'turn.start', time: 3000 },
      { type: 'assistant.message', text: 'OK', usage },
      { type: 'turn.end', time: 3800, reason: { kind: 'completed' } },
    ],
  });
  assert.deepEqual(log.metrics.summary(), {
    turns: 2,
    elapsed: 2100,
    steps: 1,
    files: 1,
    output: 8,
    tokens: 56,
    partial: false,
    rate: 5,
    cached: 16,
    version: '1.0',
    mode: 'default',
    tool: undefined,
    start: undefined,
  });
  assert.match(log.rows.at(-1).text, /^Worked for 0s • \d+:\d{2} [AP]M$/);
});

test('a late usage snapshot on resume is not a full session total or rate', () => {
  const { log } = new App(() => {});
  log.apply({
    events: [
      { type: 'turn.start', time: 1000 },
      { type: 'turn.end', time: 61000 },
      { type: 'usage', usage: { input: 1, cacheRead: 2100, output: 9 } },
    ],
  });
  assert.equal(log.metrics.summary().tokens, 2110);
  assert.equal(log.metrics.summary().partial, true);
  assert.equal(log.metrics.summary().rate, undefined);
  log.apply({
    events: [
      { type: 'turn.start', time: 63000 },
      { type: 'turn.end', time: 65000, usage: { input: 4, output: 10 } },
    ],
  });
  assert.equal(log.metrics.summary().rate, 5);
  assert.equal(log.metrics.summary().partial, true);
});

test('close idle session is only offered on a live idle row, preserving the catalog and foreground', async () => {
  const { app, target, rows } = fixture();
  const requests = [];
  app.link.call = async (message) => requests.push(message);
  for (const row of rows.slice(1)) {
    app.ui.menu = async (_, options) => assert.ok(!options.some((o) => o.value === 'release'));
    await sessionOptions(app, row.value);
  }
  app.ui.menu = async (_, options, choose) => {
    assert.ok(options.some((o) => o.value === 'release'));
    await choose('release');
  };
  app.ui.confirm = async () => {
    throw Error('cancel');
  };
  await assert.rejects(sessionOptions(app, target), /cancel/);
  assert.deepEqual(requests, []);
  app.ui.confirm = async () => {};
  await sessionOptions(app, target);
  assert.deepEqual(requests, [{ op: 'release-idle', key: 'codex/b', instanceId: 'idle-instance' }]);
  assert.equal(app.key, 'codex/a');
  assert.equal(app.live.length, 1);
  assert.equal(app.recent.find((r) => r.sessionId === 'b').key, undefined);
});

function switchingWindow() {
  const frames = [], calls = [];
  const app = new App(frame => frames.push(frame));
  app.agents = ['codex', 'agy'].map(id => ({ id, installed: true, label: id, resumable: true }));
  app.live = ['codex/one', 'codex/two', 'agy/b'].map(key => {
    const [backendId, sessionId] = key.split('/');
    return { key, backendId, sessionId, status: 'idle' };
  });
  let watch;
  function connection(alias) {
    return {
      alias, catalog: [],
      async call(m, onFrame) {
        if (m.op === 'catalog-watch') return;
        calls.push(m);
        if (m.op === 'list') return { live: app.live, backends: app.agents };
        if (m.op === 'detach') return watch?.resolve();
        if (m.op === 'open') {
          assert.equal(m.target.kind, 'resume');
          const key = m.backend + '/' + m.target.sessionId;
          app.live.push({ key, backendId: m.backend, sessionId: m.target.sessionId });
          m = { op: 'watch', key };
        }
        assert.equal(m.op, 'watch');
        const session = app.live.find(s => s.key === m.key);
        if (!session) throw Object.assign(Error('No longer running'), { code: 'not-live' });
        watch?.resolve();
        watch = Promise.withResolvers();
        onFrame({ ...session, events: [{ type: 'user.message', text: 'chat ' + m.key }] });
        return watch.promise;
      },
    };
  }
  app.link = connection('lab');
  const drop = async () => {
    app.link.closed = true;
    watch.reject(Error('connection lost'));
    await new Promise(resolve => setImmediate(resolve));
  };
  return { app, frames, calls, connection, drop };
}

test('F2, Alt+A and /agent restore the last visited conversation per host and agent, /new resets it', async () => {
  const { app, connection, calls } = switchingWindow();
  const select = arg => app.input({ action: 'quick', name: 'agent', arg });
  await app.open({ key: 'codex/two' });
  await app.open({ key: 'codex/one' });
  await select('agy');
  assert.equal(app.key, undefined);
  await app.open({ key: 'agy/b' });
  await app.input({ text: '/agent codex', ticket: 1 });
  assert.equal(app.log.firstPrompt, 'chat codex/one');
  app.pickAgent = async () => 'agy';
  await select();
  assert.equal(app.key, 'agy/b');
  assert.ok(!calls.some(m => m.op === 'open'));
  await app.input({ text: '/new', ticket: 2 });
  await select('codex');
  assert.equal(app.key, 'codex/one');
  await select('agy');
  assert.equal(app.key, undefined);
  app.link = connection('other');
  await select('codex');
  assert.equal(app.key, undefined);
});

test('an evicted session resumes using its saved ID when switching agents', async () => {
  const { app, calls } = switchingWindow();
  await app.open({ key: 'codex/two' });
  await app.switchAgent('agy');
  app.live = [];
  await app.switchAgent('codex');
  assert.equal(app.key, 'codex/two');
  assert.equal(calls.find(m => m.op === 'open').target.sessionId, 'two');
});

test('Host reconnection clears the warning, reattaches or resumes, and never replays input', async () => {
  for (const restarted of [false, true]) {
    const { app, calls, frames, connection, drop } = switchingWindow();
    await app.open({ key: 'codex/one' });
    await drop();
    assert.match(frames.at(-1).notice, /Reconnecting/);
    if (restarted) app.live = [];
    app.links.set('lab', connection('lab'));
    await app.reconnect();
    assert.equal(app.key, 'codex/one');
    assert.equal(app.log.firstPrompt, 'chat codex/one');
    assert.equal(frames.findLast(f => 'notice' in f).notice, '');
    assert.equal(calls.filter(m => m.op === 'open').length, Number(restarted));
    assert.equal(calls.filter(m => m.op === 'submit').length, 0);
  }
});

test('completion uses the original local end time and each turn duration on replay', () => {
  const { log } = new App(() => {});
  const time = new Date(2026, 11, 22, 14, 53, 5).getTime();
  for (const [ms, label] of [
    [31000, '31s'],
    [1207000, '20m 7s'],
    [3723999, '1h 2m 3s'],
  ]) {
    log.apply({ events: [{ type: 'turn.start', time: time - ms }] });
    log.apply({
      events: [
        { type: 'assistant.message', text: 'OK' },
        { type: 'turn.end', time },
      ],
    });
    assert.deepEqual(log.rows.at(-1), { kind: 'completion', text: 'Worked for ' + label + ' • 2:53 PM' });
  }
  log.apply({ events: [{ type: 'turn.start' }, { type: 'assistant.message', text: 'OK' }, { type: 'turn.end' }] });
  assert.equal(log.rows.at(-1).text, 'Completed');
});

test('shell trees hide arguments, redirections, embedded scripts and comments', () => {
  const { log } = new App(() => {});
  for (const [command, summary] of [
    [
      "cd path;cat start.js;sed -n '67,115p;175,306p' commands.js;sed -n '80,130p' manage.js;cat session-options.js;rg -n 'notice|view' ui.js",
      ['cd ; cat ; sed ; sed ; cat ; rg'],
    ],
    [
      "pwd; git status -sb; rg -n '^## 3|PUA' docs | cut -c1-550;ls x;ls y;node -v;ls z",
      ['pwd ; git status ; rg | cut ; ls ; ls ; node ; ls'],
    ],
    [
      "node --input-type=module <<'NODE'\nimport {a} from 'a';\nconsole.log(a)\nNODE\nrg -n \"'exit'|'quit'\" path |head -8;systemctl --user is-active service",
      ['node', 'rg | head ; systemctl is-active'],
    ],
    [
      "A='x;secret' /bin/git -C dir status && cargo test 2>&1 || echo $(cat x;secret) # ; secret",
      ['git status && cargo test || echo'],
    ],
    ["python -c 'one;\ntwo' | sed 's/x/y/'\ncat <<-END\n\tprivate\n\tEND\nls", ['python | sed', 'cat', 'ls']],
    ['git add file && git commit -m "do not show" ; cargo build', ['git add && git commit ; cargo build']],
    [
      "git status && git diff | head\ncargo check\nnpm test\npwd\ncat <<'END'\nprivate\nEND\nls | sort\n",
      ['git status && git diff | head', 'cargo check', 'npm test', 'pwd', 'cat', 'ls | sort'],
    ],
  ]) {
    const callId = String(log.rows.length);
    log.apply({ events: [{ type: 'tool.call', name: 'shell', argsJson: JSON.stringify({ command }), callId }] });
    assert.deepEqual(log.rows.at(-1).summary, summary);
    log.apply({ events: [{ type: 'tool.result', callId, text: 'output', isError: true }] });
    assert.deepEqual(log.rows.at(-1).summary, summary);
    assert.equal(log.rows.at(-1).text, 'shell  ' + command);
  }
});

test('image and patch trees include basenames and change kinds, including result-only diffs', () => {
  const { log } = new App(() => {});
  const changes = ['update', 'add', 'delete'].map((kind) => ({ path: '/private/' + kind + '.js', kind }));
  log.apply({
    events: [
      {
        type: 'tool.call',
        name: 'view_image',
        callId: 'img',
        argsJson: JSON.stringify({ path: 'C:\\dir\\screen shot.png' }),
      },
      { type: 'tool.call', name: 'apply_patch', callId: 'patch', argsJson: JSON.stringify({ changes }) },
      { type: 'tool.call', name: 'Edit', callId: 'edit' },
      {
        type: 'tool.result',
        callId: 'edit',
        presentation: { diffs: [{ path: 'src/file.txt', oldText: null, newText: 'private' }] },
      },
    ],
  });
  assert.deepEqual(
    log.rows.map((r) => r.summary),
    [['screen shot.png'], ['M  update.js', 'A  add.js', 'D  delete.js'], ['A  file.txt']],
  );
});

test('thinking, tools, approval and answer streaming share the turn clock', () => {
  const { app, sent } = fixture();
  const { log } = app;
  const push = (...events) => {
    app.header(log.apply({ status: 'running', activeTurn: { turnToken: 'turn' }, events }));
    return sent.findLast(frame => frame.head).head;
  };
  const delta = (time, kind, text, attemptId = 'a') => ({
    type: 'assistant.delta', attemptId, time, delta: { kind, text },
  });
  assert.equal(push({ type: 'turn.start', time: 1000 }).status, 'Working');
  assert.equal(push(delta(2000, 'reasoning', 'one'), delta(2100, 'reasoning', ' two')).activity, 'Thinking');
  assert.deepEqual(log.rows[1], { kind: 'thinking', text: 'one two', since: 2000 });
  push(delta(2200, 'reasoning', '\n三'), delta(2300, 'reasoning', '四'));
  assert.deepEqual(sent.at(-1).edits, [[1, { append: '\n三四' }]]);
  assert.equal(log.reply(), undefined);
  assert.equal(push({ type: 'tool.call', callId: 'tool', name: 'shell', time: 9000 }).activity, 'Running shell');
  assert.equal(log.rows[1].duration, 7000);
  assert.equal(log.rows[1].text, 'one two\n三四');
  const wait = push({ type: 'permission.request', request: { requestId: 'p' } });
  assert.equal(wait.status, 'Waiting');
  assert.equal(wait.activity, undefined);
  assert.equal(push({ type: 'permission.settled', requestId: 'p' }).activity, 'Running shell');
  assert.equal(push({ type: 'tool.result', callId: 'tool' }).activity, undefined);
  assert.equal(push(delta(10000, 'reasoning', 'checking', 'b')).activity, 'Thinking');
  const answer = push(delta(14000, 'text', 'ye', 'b'));
  assert.equal(answer.activity, 'Generating');
  assert.equal(answer.since, 1000);
  assert.equal(log.rows[3].duration, 4000);
  app.header(log.apply({ status: 'idle', events: [
    { type: 'assistant.message', time: 16000, attemptId: 'b', blocks: [
      { type: 'reasoning', text: 'checked' }, { type: 'text', text: 'yes' },
    ] },
    { type: 'assistant.attempt.end', attemptId: 'b', outcome: 'committed' },
    { type: 'turn.end', time: 17000 },
  ] }));
  assert.equal(sent.at(-1).head.activity, undefined);
  assert.equal(log.rows[3].duration, 4000);
  assert.equal(log.rows[3].text, 'checked');
  assert.deepEqual(log.rows.map(r => r.kind), ['user', 'thinking', 'tool', 'thinking', 'assistant', 'completion']);
  assert.equal(log.reply(0), 'yes');
  assert.equal(log.reply(), 'yes');
  assert.doesNotMatch(log.markdown(), /checked|one two/);
  assert.match(log.rows.at(-1).text, /^Worked for 16s/);
});

test('replayed thoughts are folded without invented timings and aborted streams leave no preview', () => {
  const { log } = new App(() => {});
  const delta = { type: 'assistant.delta', attemptId: 'a', time: 2000, delta: { kind: 'reasoning', text: 'draft' } };
  log.apply({ events: [
    { type: 'assistant.message', blocks: [{ type: 'reasoning', text: 'summary' }, { type: 'text', text: 'reply' }] },
    { ...delta, parentCallId: 'child' },
    { type: 'turn.start', time: 1000 }, delta,
    { type: 'assistant.attempt.end', attemptId: 'a', outcome: 'aborted' },
  ] });
  assert.equal(log.activity, undefined);
  assert.equal(log.rows[0].done, true);
  assert.equal(log.rows[0].duration, undefined);
  assert.equal(log.rows.filter(r => r.kind === 'thinking').length, 1);
  assert.equal(log.reply(), 'reply');
  log.apply({ events: [
    { ...delta, attemptId: 'retry' },
    { type: 'turn.end', time: 6000, reason: { kind: 'interrupted' } },
  ] });
  assert.equal(log.activity, undefined);
  assert.equal(log.rows.at(-2).failed, true);
  assert.equal(log.rows.at(-2).duration, 4000);
  assert.equal(log.rows.at(-1).text, 'Stopped');
});

test('Connect returns to the last foreground session on each host, including evicted sessions', async () => {
  const { app, connection, calls } = switchingWindow();
  app.links.set('lab', app.link);
  app.links.set('other', connection('other'));
  await app.open({ key: 'codex/two' });
  await app.open({ key: 'agy/b' });
  await app.switchHost('other');
  assert.equal(app.key, undefined);
  await app.open({ key: 'codex/one' });
  await app.switchHost('lab');
  assert.equal(app.key, 'agy/b');
  assert.equal(app.agent, 'agy');
  assert.equal(app.log.firstPrompt, 'chat agy/b');
  assert.ok(!calls.some(m => m.op === 'open'));
  app.live = app.live.filter(s => s.key !== 'codex/one');
  await app.switchHost('other');
  assert.equal(app.key, 'codex/one');
  assert.equal(calls.find(m => m.op === 'open').target.kind, 'resume');
  app.newChat('codex');
  await app.switchHost('lab');
  await app.switchHost('other');
  assert.equal(app.key, undefined);
});

test('CLI-only rename provides instructions for the selected host without sending a prompt or claiming native rename', async () => {
  const {app, target, calls} = fixture();
  const row = app.recent.find(s => s.sessionId === target.session);
  row.actions = [];
  row.renameInCli = {resume:"example --resume 's 1'", command:'/rename'};
  let detail;
  app.ui.menu = async (_, rows, visit) => visit(rows.find(r => r.value === 'rename-cli').value);
  app.ui.choose = async (title, _, text) => { detail = text; throw Error('stop before copying'); };
  await assert.rejects(sessionOptions(app, target), /stop before copying/);
  assert.match(detail, /example --resume 's 1'/);
  assert.match(detail, /lab/);
  assert.match(detail, /\/rename <new title>/);
  assert.deepEqual(calls, []);
  row.actions.push('rename');
  app.ui.menu = async (_, rows) => assert.deepEqual(rows.filter(r => r.value?.startsWith('rename')).map(r=>r.value), ['rename']);
  await sessionOptions(app, target);
});

test('archiving before the catalog arrives preserves the Host actions and CLI rename entry', async () => {
  const { app, target } = fixture();
  app.link.catalog = [];
  const row = app.recent.find(s => s.sessionId === target.session);
  row.actions = ['archived'];
  row.renameInCli = { resume:'example --resume ' + row.sessionId, command: '/rename' };
  app.ui.menu = async (_, rows, visit) => visit(rows.find(r => r.value === 'archived').value);
  app.link.call = async () => {
    app.live = [];
    return { archived: true };
  };
  await sessionOptions(app, target);
  const [saved] = app.link.catalog;
  assert.deepEqual(saved.actions, row.actions);
  assert.deepEqual(saved.renameInCli, row.renameInCli);
  assert.equal(saved.key, undefined);
});

test('late older history cannot undo a native reset or finish the new page request', async () => {
  const { app, sent } = fixture();
  const { log } = app;
  const old = Promise.withResolvers();
  const fresh = Promise.withResolvers();
  const pages = [old, fresh];
  app.link.call = async () => pages.shift().promise;
  app.header = () => {};
  log.cursor = 0;
  const request = { action:'olderHistory', draft:app.id };
  const first = app.input(request);
  log.apply({ instanceId:'i', events:[{ type:'session.reset', historyInstance:'i' }] });
  const second = app.input(request);
  old.resolve({events:[{type:'user.message', text:'obsolete'}]});
  await first;
  assert.ok(log.loading);
  fresh.resolve({events:[{type:'user.message', text:'kept'}]});
  await second;
  assert.deepEqual(log.rows.map(r => r.text), ['kept']);
  assert.equal(sent.filter(r => r.prepend).length, 1);
});

test('earlier pages preserve live row identity, current status, stream deltas and goal boundaries', async () => {
  const {app, sent} = fixture();
  const {log} = app;
  const goal = {id: 'g', objective:'Historical prompt', phase:'complete'};
  log.cursor = 0;
  log.apply({instanceId:'instance', events:[
    {type:'goal.change', goal, historical:true},
    {type:'turn.start', time:100},
    {type:'assistant.delta', attemptId:'live', delta:{kind:'text',text:'latest'}},
  ]});
  assert.equal(log.rows.some(r=>r.kind==='goal'), false);
  const page = Promise.withResolvers();
  app.link.call = async req => {
    assert.deepEqual(req, {op:'history-older', key:app.key, instanceId:'instance', cursor:0});
    return page.promise;
  };
  app.header = () => {};
  const request = {action:'olderHistory', draft:app.id};
  const pending = app.input(request);
  await app.input(request);
  page.resolve({events:[
    {type:'user.message', text:'earliest'},
    {type:'assistant.message', blocks:[{type:'text',text:'before'}]},
    {type:'goal.message', goal:{...goal, phase:'active'}},
    {type:'assistant.message', blocks:[{type:'text',text:'goal answer'}]},
  ]});
  await pending;
  assert.equal(sent.at(-1).prepend.length,4);
  assert.equal(sent.at(-1).older,false);
  assert.equal(log.reply(0),'before');
  assert.equal(log.reply(2),'goal answer');
  assert.equal(log.goal,goal);
  assert.equal(log.rows[2].progress,'complete');
  assert.match(log.markdown('historical'),/## Goal/);
  const edits = log.apply({events:[{type:'assistant.delta',attemptId:'live',delta:{kind:'text',text:'!'}}]});
  assert.equal(edits[0][0],5);
  assert.equal(log.rows[5].text,'latest!');
  log.apply({events:[{type:'goal.change',goal:{...goal,phase:'paused'}},{type:'goal.change',operation:'clear'}]});
  assert.equal(log.rows[2].progress,'cleared');
  assert.equal(log.goal,null);
  assert.equal(log.rows.filter(r=>r.kind==='goal').length,1);
});

test('a late history page cannot enter a different session', async () => {
  const {app, sent} = fixture();
  app.log.cursor = 0;
  const page = Promise.withResolvers();
  app.link.call = () => page.promise;
  const pending = app.input({action:'olderHistory', draft:app.id});
  app.log = new app.log.constructor();
  page.resolve({events:[{type:'user.message',text:'stale'}]});
  await pending;
  assert.equal(app.log.rows.length,0);
  assert.equal(sent.some(s=>s.prepend),false);
});

test('each distinct native objective gets its own row even when the harness reuses a goal id', () => {
  const {app:{log}} = fixture();
  const event = (objective, phase) => ({type:'goal.change', operation:'update', goal:{id:'same', objective, phase}});
  log.apply({events:[event('first','active'),event('first','paused'),event('second','active'),event('second','complete')]});
  assert.deepEqual(log.rows.filter(r=>r.kind==='goal').map(r=>[r.text,r.progress]), [
    ['first','paused'],['second','complete'],
  ]);
  log.prepend([{type:'goal.message',goal:{id:'same',objective:'original',phase:'active'}}]);
  assert.equal(log.rows[0].text,'original');
  assert.equal(log.rows[0].progress,'previous');
});
