import { trackMaintenance } from '../agent-host/lib/agents/harness-maintenance.js';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync, readFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { setImmediate as tick } from 'node:timers/promises';
import { Notifications, defaults } from '../agent-host/lib/notifications/service.js';
import { NotificationEvents } from '../agent-host/lib/notifications/events.js';
import { formatNotification, kittyNotification } from '../agent-host/lib/notifications/delivery.js';
import { notificationSettings, syncNotifications } from '../agent-host/lib/tui/notifications.js';
import { cancel } from '../agent-host/lib/tui/ui.js';

const start = { type: 'turn.start', turn: 1, time: 1000 };
const end = { type: 'turn.end', turn: 1, time: 205000, reason: { kind: 'completed' } };
const approval = { type: 'permission.request', request: { requestId: 'a', command: 'secret-command' } };
function source() {
  const sent = [];
  const events = new NotificationEvents(item => sent.push(item));
  const live = { label: 'Codex', backendId: 'codex', key: 'codex/1', session: { cwd: homedir() + '/PUA' },
    activity: {}, title: 'Test chat', queue: [] };
  return { events, live, sent, push: (...batch) => events.receive(live, batch) };
}

function fixture(t, deliver) {
  const dir = mkdtempSync(join(tmpdir(), 'pua-alerts-'));
  const directory = { read: async () => [{ auth: 'openSsh', host: 'lab', name: 'qh01' }] };
  const service = new Notifications(dir, directory, deliver);
  t.after(() => { service.dispose(); rmSync(dir, { recursive: true, force: true }); });
  const view = () => {
    const client = new EventEmitter();
    const sent = [];
    client.send = data => sent.push(JSON.parse(data));
    client.call = m => service.command(client, m);
    client.sent = sent;
    return client;
  };
  return { service, view, dir, directory };
}

test('one completion after queued prompts, excluding replay, subagents and cancellation', async () => {
  const { live, sent, push } = source();
  push({ ...start, replay: true }, { ...end, replay: true }, end, start, { ...end, parentCallId: 'sub' });
  live.queue.push({});
  push(end);
  live.queue.pop();
  push(start, { ...end, reason: { kind: 'interrupted' } });
  live.nativePending = 1;
  push(start, end);
  live.nativePending = 0;
  push(start, end, end);
  await tick();
  assert.equal(sent.length, 1);
  assert.deepEqual(formatNotification('qh01', sent[0], defaults), {
    title: '✓ Turn completed', body: 'qh01\nCodex · Test chat\n~/PUA · 3m 24s', critical: false });
});

test('approvals, asks, plan review and questions retract by ID and disclose no secrets', async () => {
  const { push, sent } = source();
  push(start, { ...approval, autoGranted: true }, approval, approval,
    { type: 'permission.settled', requestId: 'a' },
    { type: 'ask.request', askId: 'b' }, { type: 'ask.settled', askId: 'b' },
    { type: 'question.request', request: { requestId: 'c', questions: [{ secret: true, question: 'secret-value' }] } },
    { type: 'question.settled', requestId: 'c' }, end);
  push({ type: 'question.request', request: { requestId: 'd', questions: [{ intent: { kind: 'plan-review' } }] } });
  await tick();
  assert.deepEqual(sent.filter(i => i.event).map(i => i.event),
    ['Approval required', 'Queued question', 'Queued question', 'Review plan']);
  assert.doesNotMatch(JSON.stringify(sent), /secret/);
  for (const i of [0, 2, 4]) assert.equal(sent[i].token, sent[i + 1].close);
});

test('manual and automatic compaction, failures, crash, auth and background task boundaries', async () => {
  const { push, sent, events, live } = source();
  push(start, { type: 'compaction.start', trigger: 'auto' }, { type: 'compaction.end', ok: true });
  assert.equal(sent.length, 0);
  push({ type: 'compaction.end', ok: false }, { ...end, reason: { kind: 'failed' } });
  push(start, { type: 'compaction.start', trigger: 'manual' }, { type: 'compaction.end', ok: true }, end);
  push(start, { type: 'notice', key: 'codex-hint:auth' }, { ...end, reason: { kind: 'failed' } });
  push({ type: 'task.start', taskId: 1, kind: 'shell' }, { type: 'task.end', taskId: 1, status: 'failed' },
    { type: 'task.end', taskId: 1, status: 'failed' }, { type: 'subagent.end' }, start);
  events.end(live, 'ended');
  await tick();
  assert.deepEqual(sent.map(i => i.event), ['Compaction failed', 'Compaction completed', 'Sign-in required',
    'Background task failed', 'Agent stopped unexpectedly']);
});

test('stalls and retries are delayed, cancelled on progress and silent during approvals', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { push, sent } = source();
  push(start);
  t.mock.timers.tick(119999);
  assert.equal(sent.length, 0);
  t.mock.timers.tick(1);
  push(approval);
  t.mock.timers.tick(130000);
  push({ type: 'permission.settled', requestId: 'a' }, end, start, { type: 'notice', key: 'retry:3' });
  t.mock.timers.tick(59999);
  push({ type: 'notice', key: 'retry:3' });
  t.mock.timers.tick(1);
  push({ type: 'assistant.message' }, end);
  assert.deepEqual(sent.filter(i => i.event).map(i => i.event),
    ['Agent unresponsive', 'Approval required', 'Still reconnecting']);
});

test('thresholds deduplicate across chats and re-arm on window reset', () => {
  const { events, sent } = source();
  for (const left of [40, 19, 14, 10, 8, 4, 0, 0, 100]) events.quota('Codex', 'codex', 'seven_day', left, 1);
  for (const left of [20, 10, 8, 5, 5]) events.quota('Codex', 'codex', 'five_hour', left, 1);
  assert.deepEqual(sent.map(i => i.event), ['Weekly · 19% left', 'Weekly · 10% left', 'Weekly · 4% left',
    'Weekly quota exhausted', 'Weekly quota reset', 'Short window · 10% left', 'Short window · 5% left']);
});

test('maintenance only reports final outcomes and deduplicates available versions', async () => {
  const { events, sent } = source();
  const row = { id: 'codex', label: 'Codex' };
  for (let i = 0; i < 2; i++) events.update(row, { current: '1', latest: '2', available: true });
  const outcomes = [];
  const track = (job, promise) => trackMaintenance(row, {
    ...job, promise, listeners: [outcome => outcomes.push({ outcome, sent: sent.length })],
  }, events);
  track({ kind: 'update' }, Promise.resolve({ ok: true }));
  track({ kind: 'version', version: '1' }, Promise.resolve({ ok: false }));
  track({ kind: 'uninstall' }, Promise.reject(Error('sensitive')));
  track({ kind: 'login', cancelled: true }, Promise.resolve());
  await tick();
  assert.deepEqual(sent.map(i => i.event), ['Update available', 'Update completed', 'Version install failed', 'Uninstall failed']);
  assert.deepEqual(outcomes.map(x => x.sent), [1, 2, 3, 4]);
  assert.deepEqual(outcomes.slice(0, 3).map(x => x.outcome.durationMs), sent.slice(1).map(x => x.duration));
  assert.equal(sent[1].title, '1 → 2');
  assert.doesNotMatch(JSON.stringify(sent), /sensitive/);
});

test('one desktop delivery across windows, click goes to the right host, approvals withdraw even in flight', async t => {
  const calls = [];
  let closed = 0;
  const { service, view } = fixture(t, async (notice, open) => {
    calls.push({ notice, open });
    return () => { closed++; };
  });
  service.configure({ method: 'Desktop' });
  const a = view(), b = view();
  await a.call({ action: 'client', alias: 'lab', key: 's' });
  await b.call({ action: 'client', alias: '', key: 's' });
  const item = { key: 's', agent: 'Codex', group: 'approval', attention: true, event: 'Approval required', token: 'a' };
  await service.display(item, 'lab');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].notice.title, '! Approval required');
  assert.equal(calls[0].notice.body, 'qh01\nCodex');
  calls[0].open();
  assert.deepEqual(a.sent, [{ op: 'notification-open', key: 's', host: 'lab' }]);
  assert.deepEqual(b.sent, []);
  await service.display({ close: 'a' }, 'lab');
  const next = service.display(item);
  await service.display({ close: 'a' });
  await next;
  assert.equal(closed, 2);
  a.emit('close');
  b.emit('close');
  await service.display({ group: 'complete', event: 'Turn completed' });
  assert.equal(calls.length, 3);
});

test('settings persist; filtered and unfocused delivery select one terminal without echoing to peers', async t => {
  const { service, view, dir, directory } = fixture(t);
  const local = view(), remote = view(), peer = view();
  const item = { key: 's', group: 'complete', event: 'Turn completed' };
  await local.call({ action: 'settings', changes: { method: 'Terminal', condition: 'Background sessions' } });
  assert.equal(new Notifications(dir, directory).settings.method, 'Terminal');
  await assert.rejects(local.call({ action: 'settings', changes: { method: 'wrong' } }));
  await local.call({ action: 'client', terminal: true, alias: '', key: 's', focused: true });
  await remote.call({ action: 'client', terminal: true, alias: 'lab', key: 't' });
  await peer.call({ action: 'watch' });
  await service.display(item);
  await service.display(item, 'lab');
  assert.equal(remote.sent.length + local.sent.length, 1);
  assert.equal(peer.sent.length, 0);
  service.configure({ condition: 'Unfocused' });
  await service.display(item);
  assert.equal(remote.sent.length + local.sent.length, 1);
  assert.equal((await local.call({ action: 'test' })).via, 'Terminal');
  assert.equal(local.sent.length, 1);
});

test('Kitty OSC 99 uses the bundled PUA PNG, safe payloads and tmux wrapping', () => {
  const item = { group: 'complete', title: 'private\x1b]52;c;x\x07', agent: 'Codex', event: 'Turn completed', preview: 'secret' };
  const notice = formatNotification('qh01', item, defaults);
  assert.doesNotMatch(notice.body, /secret|\x1b|\x07/);
  const raw = kittyNotification('pua-a', notice, false);
  const parts = [...raw.matchAll(/p=icon;([^\x1b]+)/g)].map(m => m[1]);
  assert.deepEqual(Buffer.from(parts.join(''), 'base64'), readFileSync(new URL('../agent-host/lib/notifications/pua.png', import.meta.url)));
  assert.ok(kittyNotification('pua-a', notice, true).startsWith('\x1bPtmux;\x1b\x1b]99;'));
  assert.match(kittyNotification('pua-a', null, false), /p=close/);
});

test('local, aliased and long SSH hostnames always get a separate first body line', () => {
  const item = { group: 'complete', agent: 'Codex', event: 'Turn completed', title: 'PUA', key: 'k', cwd: '~/src', duration: 3500 };
  for (const host of ['zxcx0445', 'qh01', 'long-remote-system-name']) {
    const notice = formatNotification(host, item, defaults);
    assert.equal(notice.title, '✓ Turn completed');
    assert.equal(notice.body, host + '\nCodex · PUA\n~/src · 3s');
    const hidden = { ...defaults, title: false, workspace: false, duration: false };
    assert.equal(formatNotification(host, item, hidden).body, host + '\nCodex');
  }
});

test('Settings is backed by the local Host even during a remote conversation', async t => {
  const { view, service } = fixture(t);
  const local = view();
  const app = { links: new Map([['', local]]), link: { alias: 'lab' }, notificationView: { terminal: true },
    connection: async alias => { assert.equal(alias, ''); return local; },
    ui: { choose: async (_, rows) => {
      if (rows.some(r => r.value === 'preview' && r.detail === 'Off')) return 'preview';
      throw cancel;
    } } };
  syncNotifications(app);
  assert.equal(service.clients.get(local).alias, 'lab');
  await assert.rejects(notificationSettings(app), e => e === cancel);
  assert.equal(service.settings.preview, true);
});

test('SSH alerts ignore transient disconnections and pair a single loss with its recovery', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { service, view } = fixture(t);
  const local = view();
  service.configure({ method: 'Terminal' });
  await local.call({ action: 'client', terminal: true });
  service.connection('lab', false);
  t.mock.timers.tick(29999);
  service.connection('lab', true);
  service.connection('lab', false);
  service.connection('lab', false);
  t.mock.timers.tick(29999);
  await tick();
  assert.equal(local.sent.length, 0);
  t.mock.timers.tick(1);
  await tick();
  service.connection('lab', true);
  service.connection('lab', true);
  await tick();
  assert.equal(local.sent.length, 2);
  assert.match(local.sent[0].notice.title, /Connection lost/);
  assert.match(local.sent[1].notice.title, /Connection restored/);
  for (const { notice } of local.sent) assert.match(notice.body, /^qh01\n/);
});

test('a remote question preview only crosses the owner channel while explicitly enabled', async t => {
  const { service } = fixture(t);
  const { service: peer } = fixture(t);
  let relay;
  const frames = [];
  service.subscribe({ attach(view) {
    relay = view;
    view.on('message', data => peer.command(view, JSON.parse(data)));
    view.send = data => frames.push(JSON.parse(data).item);
  } }, 'lab');
  const ask = { group: 'question', event: 'Queued question', preview: 'Choose an option' };
  peer.configure({ enabled: false });
  peer.publish(ask);
  service.configure({ preview: true });
  peer.publish(ask);
  service.configure({ question: false });
  peer.publish(ask);
  relay.close();
  peer.publish(ask);
  assert.deepEqual(frames.map(f => f.preview), [undefined, ask.preview, undefined]);
  assert.equal(service.watches.size, 0);
});

test('direct SSH prefers Kitty over the server desktop, with paired device display names', async t => {
  const { service, view } = fixture(t, () => assert.fail('wrong desktop'));
  service.gateway = { name: 'home', state: () => ({ devices: [{ id: 'xyz', name: 'Lab' }] }) };
  const terminal = view();
  await terminal.call({ action: 'client', terminal: true, ssh: true });
  const item = { group: 'complete', event: 'Turn completed', agent: 'Codex' };
  await service.display(item);
  await service.display(item, '@xyz');
  assert.match(terminal.sent[0].notice.body, /^home\n/);
  assert.match(terminal.sent[1].notice.body, /^Lab\n/);
});
