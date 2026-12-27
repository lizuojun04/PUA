import assert from 'node:assert/strict';
import { test } from 'node:test';
import { EventEmitter, once } from 'node:events';
import { PassThrough } from 'node:stream';
import { setImmediate as tick } from 'node:timers/promises';
import { multiplex } from '../agent-host/lib/service/multiplex.js';
import { sharedViews } from '../agent-host/lib/service/shared-views.js';
import { serve } from '../agent-host/lib/agents/routes.js';
import { compactHistory } from '../agent-host/lib/agents/session-history.js';
import { App } from '../agent-host/lib/tui/app.js';

const key = 'custom/abc';
const meta = { key, instanceId: 'epoch', capabilities: {}, backendId: 'custom', status: 'idle' };
const call = { type: 'tool.call', name: 'shell', argsJson: '{}', callId: 'one', presentation: { card: 'terminal', title: 'pwd' } };
const result = { type: 'tool.result', callId: 'one', text: 'long output'.repeat(1000), presentation: { card: 'terminal' } };
const initial = [call, result];

function fixture(t) {
  const input = new PassThrough(), output = new PassThrough(), listeners = new Set();
  const counts = { copies: 0, hosts: 0, catalogs: 0, tools: 0 };
  const hub = {
    state: { watch(push) { counts.hosts++; push({ op: 'host-state', revision: 1 }); } },
    catalogs: { watch(backend, cwd, push) {
      counts.catalogs++;
      push({ sessions: [{ id: 'abc' }] });
      return () => counts.catalogs--;
    } },
    async start({ reload }) {
      if (reload) for (const listener of listeners) listener({ op: 'closed', key, reason: 'reload' });
      return key;
    },
    async view() { return { ...meta, title: 'renamed', feed: 'local/session' }; },
    async prepareAttachment() {
      await tick();
      return push => {
        counts.copies++;
        listeners.add(push);
        return { ...meta, events: initial, detach: () => listeners.delete(push) };
      };
    },
    toolDetail(k, epoch, id) {
      assert.deepEqual([k, epoch, id], [key, meta.instanceId, call.callId]);
      counts.tools++;
      return { events: initial };
    },
  };
  const remote = multiplex(output, input, socket => serve(socket, hub));
  const relay = sharedViews(multiplex(input, output));
  t.after(() => { relay.close(); remote.close(); });
  function client() {
    const socket = new EventEmitter(), pushes = [], pending = new Map();
    let next = 0;
    socket.close = () => socket.emit('close');
    socket.send = text => {
      const frame = JSON.parse(text);
      if (frame.id) pending.get(frame.id)(frame);
      else pushes.push(frame);
    };
    relay.attach(socket);
    const request = (op, args = {}) => new Promise(resolve => {
      pending.set(++next, resolve);
      socket.emit('message', JSON.stringify({ op, id: next, ...args }));
    });
    return { socket, pushes, request };
  }
  return { counts, client, listeners, remote };
}

test('one SSH relay shares watches, snapshots and incremental events, down closes every viewport', async t => {
  const { client, counts, listeners, remote } = fixture(t);
  const a = client(), b = client();
  for (const view of [a, b]) {
    await view.request('host-watch');
    await view.request('catalog-watch', { backend: 'custom' });
    assert.deepEqual(view.pushes.map(p => p.op), ['ready', 'host-state', 'session-catalog']);
  }
  assert.equal(counts.hosts, 1);
  assert.equal(counts.catalogs, 1);
  const [left, right] = await Promise.all([
    a.request('attach', { key }),
    b.request('open', { backend: 'custom', target: { kind: 'resume', sessionId: 'abc' } }),
  ]);
  assert.equal(counts.copies, 1);
  assert.equal(listeners.size, 1);
  assert.deepEqual(left.result.events, right.result.events);
  assert.equal(left.result.events[0].detailRef, 'epoch');
  assert.equal(left.result.events[1].text, undefined);
  const push = event => { for (const listener of listeners) listener({ op: 'events', key, events: [event] }); };
  push({ type: 'assistant.delta', attemptId: 'r', text: 'stream' });
  push({ type: 'assistant.attempt.end', attemptId: 'r' });
  push({ type: 'assistant.message', text: 'reply' });
  for (const view of [a, b]) assert.equal(view.pushes.filter(p => p.op === 'events').length, 3);
  const c = client();
  const late = await c.request('attach', { key });
  assert.equal(late.result.title, 'renamed');
  assert.equal(late.result.events.length, 4);
  assert.equal(late.result.events.at(-1).text, 'reply');
  assert.equal(counts.copies, 1);
  assert.equal((await b.request('session-reload', { key })).error.code, 'session-busy');
  await b.request('detach', { key });
  a.socket.close();
  assert.equal(listeners.size, 1);
  push({ type: 'assistant.message', text: 'more' });
  assert.equal(c.pushes.at(-1).events[0].text, 'more');
  assert.equal(b.pushes.at(-1).events[0].text, 'reply');
  await c.request('detach', { key });
  assert.equal(listeners.size, 0);
  const closed = Promise.all([once(b.socket, 'close'), once(c.socket, 'close')]);
  remote.close();
  await closed;
  assert.equal(counts.catalogs, 0);
});

test('a visible TUI tool lazily restores the full detail for its own session only', async t => {
  const { client, counts } = fixture(t);
  const a = client(), { result: snapshot } = await a.request('attach', { key });
  const app = new App(() => {});
  app.link = { alias: 'test', call: msg => a.request(msg.op, msg).then(res => res.result) };
  app.key = key;
  app.header = () => {};
  app.log.apply(snapshot);
  const event = { action: 'toolDetail', draft: app.id, instance: 'epoch', row: 0 };
  await app.input({ ...event, instance: 'old' });
  assert.equal(counts.tools, 0);
  await app.input(event);
  assert.equal(counts.tools, 1);
  assert.equal(app.log.rows[0].body, result.text);
  assert.equal(app.log.rows[0].detailRef, undefined);
});

test('compaction preserves media, failed, nested, ambiguous and running tools', () => {
  for (const rows of [[call], [call, { ...result, isError: true }], [call, { ...result, images: [{ id: 'x' }] }],
    [call, result, call], [call, { ...result, parentCallId: 'parent' }]]) {
    assert.deepEqual(compactHistory(rows, 'epoch'), rows);
  }
});

test('switching away before the snapshot cancels only that reader and a sole reader can reload', async t => {
  const { client, listeners } = fixture(t);
  const a = client(), b = client();
  const preparing = a.request('attach', { key });
  const other = b.request('attach', { key });
  await a.request('detach', { key });
  assert.equal((await preparing).error.code, 'attachment-cancelled');
  assert.ok((await other).ok);
  const reloaded = await b.request('session-reload', { key, channelId: 'channel', instanceId: meta.instanceId });
  assert.equal(reloaded.result.key, key);
  assert.equal(listeners.size, 0);
  assert.ok((await a.request('attach', { key })).ok);
  const late = b.request('attach', { key });
  await b.request('detach', { key });
  assert.equal((await late).error.code, 'attachment-cancelled');
  a.socket.close();
  assert.equal(listeners.size, 0);
});

test('folded changes preserve the tool summary and file statistics', () => {
  const diff = { path: '/repo/main.js', oldText: null, newText: 'x'.repeat(5000) };
  const presentation = { card: 'diff', diffs: [diff] };
  const events = compactHistory([{ ...call, presentation, name: 'apply_patch' }, { ...result, presentation }], 'epoch');
  assert.ok(JSON.stringify(events).length < 1000);
  const app = new App(() => {});
  app.log.apply({ events });
  assert.deepEqual(app.log.rows[0].summary, ['A  main.js']);
  assert.ok(app.log.metrics.paths.has(diff.path));
});
