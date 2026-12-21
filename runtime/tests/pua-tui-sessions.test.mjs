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
  app.agents = ['codex', 'acp:agy'].map((id) => ({ id, label: id, installed: true }));
  app.key = 'codex/a';
  app.session = 'a';
  app.log.apply({ events: [{ type: 'user.message', text: 'foreground' }] });
  const row = { backendId: 'codex', sessionId: 'b', cwd: '/chosen', title: 'Chosen' };
  app.live = [
    { ...row, key: 'codex/b', instanceId: 'idle-instance', status: 'idle' },
    { backendId: 'codex', sessionId: 'a', key: 'codex/a', title: 'Open', status: 'running', lastActive: 5 },
  ];
  app.link = {
    alias: 'lab',
    catalog: [
      { ...row, pinned: true },
      { backendId: 'codex', sessionId: 'c', title: 'Sleeping' },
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

test('fork and handoff read the targeted conversation without taking over the foreground watch', async () => {
  for (const action of ['fork', 'handoff']) {
    const { app, calls, opened, sent, target } = fixture();
    const steps = [action];
    app.ui.ask = async ({ form }) => {
      assert.equal(action, 'handoff');
      assert.equal(form.values.agent, 'acp:agy');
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
    assert.deepEqual(calls[0], { op: 'attach', key: 'codex/b' });
    if (action === 'fork') {
      assert.deepEqual(calls[1].messages, [{ role: 'user', text: 'selected' }]);
      assert.equal(calls[1].sessionId, 'b');
      assert.deepEqual(opened, [{ agent: 'codex', session: 'branch', cwd: '/chosen' }]);
    } else {
      assert.deepEqual(calls[1], { op: 'handoff', key: 'codex/b' });
      assert.deepEqual(opened, [{ agent: 'acp:agy', cwd: '/chosen' }]);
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
  assert.equal(log.rows.at(-1).text, 'Done');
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
