import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

const MINUTE = 60_000;
const create = { backendId: 'codex', target: { kind: 'create', cwd: '/isolated' } };

const MARKERS = ['DSH_GO_RUNTIME_ROOT'];

function fixture(t, { phone = false, status = 'idle', options = {} } = {}) {
  const saved = MARKERS.map(name => process.env[name]);
  for (const name of MARKERS) delete process.env[name];
  if (phone) process.env.DSH_GO_RUNTIME_ROOT = '/host/runtime';
  t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: 0 });
  const root = mkdtempSync(join(tmpdir(), 'agent-host-limits-'));
  const sessions = [];
  const hosts = [];
  const backend = { id: 'codex', async open(target, host) {
    hosts.push(host);
    const id = target.kind === 'resume' ? target.sessionId : `s${sessions.length + 1}`;
    const session = {
      ref: { backendId: 'codex', sessionId: id }, cwd: '/isolated', status, capabilities: {},
      history: async () => [{ type: 'session.ready', sessionId: id, cwd: '/isolated' }],
      subscribe: listener => { session.emit = listener; return () => {}; },
      async dispose() { session.status = 'disposed'; },
    };
    sessions.push(session);
    return session;
  } };
  const hub = new AgentHub({ dataRoot: root,
    load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [] }), ...options });
  t.after(async () => {
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
    MARKERS.forEach((name, i) => {
      if (saved[i] === undefined) delete process.env[name];
      else process.env[name] = saved[i];
    });
  });
  return { hub, sessions, hosts };
}

const settle = () => new Promise(resolve => setImmediate(resolve));

test('a phone runs two busy sessions and refuses a third', async t => {
  const { hub, sessions } = fixture(t, { phone: true, status: 'running' });
  await hub.start(create);
  await hub.start(create);
  await assert.rejects(hub.start(create), { code: 'too-many-sessions' });
  assert.equal(sessions.length, 2);
});

test('a phone retires an unobserved idle session after ten minutes, a computer after thirty', async t => {
  for (const [phone, minutes] of [[true, 10], [false, 30]]) {
    await t.test(phone ? 'phone' : 'computer', async t => {
      const { hub, sessions } = fixture(t, { phone });
      await hub.start(create);
      t.mock.timers.tick((minutes - 1) * MINUTE);
      await settle();
      assert.equal(sessions[0].status, 'idle');
      t.mock.timers.tick(2 * MINUTE);
      await settle();
      assert.equal(sessions[0].status, 'disposed');
    });
  }
});

test('phone and computer both leave the native sandbox policy intact', async t => {
  for (const phone of [true, false]) {
    await t.test(phone ? 'phone' : 'computer', async t => {
      const { hub, hosts } = fixture(t, { phone });
      await hub.start(create);
      assert.equal(hosts[0].sandboxAvailable, undefined);
    });
  }
});

test('explicit limits override the phone defaults', async t => {
  const { hub, sessions } = fixture(t, { phone: true, status: 'running', options: { maxLive: 3 } });
  for (let i = 0; i < 3; i++) await hub.start(create);
  assert.equal(sessions.length, 3);
});

test('a reopened session keeps its MCP key; another session gets its own', async t => {
  const keys = [];
  const { hub } = fixture(t, { options: { mcpServers: async (_cwd, key) => { keys.push(key); return []; } } });
  const key = await hub.start(create);
  await hub.close(key);
  await hub.start(create);
  assert.equal(await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1' } }), key);
  assert.equal(keys[2], keys[0]);
  assert.notEqual(keys[1], keys[0]);
});

test('background work outlives foreground idle, capacity pressure and the last observer', async t => {
  const { hub, sessions } = fixture(t, { options: { maxLive: 1 } });
  const key = await hub.start(create);
  const observer = hub.attach(key, () => {});
  const active = sessions[0];
  active.emit([
    { type: 'turn.start', turn: 1 },
    { type: 'task.start', taskId: 'shell', background: true },
    { type: 'subagent.start', agentId: 'child', background: true, parentCallId: 'tool' },
    { type: 'turn.end', turn: 1, reason: { kind: 'completed' } },
    { type: 'session.status', status: 'idle' },
  ]);
  observer.detach();
  t.mock.timers.tick(31 * MINUTE);
  assert.equal(hub.busy, true);
  assert.equal(hub.canRestart, false);
  await assert.rejects(hub.start(create), { code: 'too-many-sessions' });
  active.emit([{ type: 'tasks.snapshot', taskIds: [] }]);
  assert.equal(hub.busy, true);
  active.emit([{ type: 'subagent.end', agentId: 'child', status: 'completed' }]);
  assert.equal(hub.canRestart, true);
  active.emit([{ type: 'tasks.snapshot', taskIds: ['task'] }]);
  assert.equal(hub.busy, true);
  active.emit([{ type: 'task.end', taskId: 'task', status: 'failed' }]);
  assert.equal(hub.busy, false);
  t.mock.timers.tick(31 * MINUTE);
  await settle();
  assert.equal(active.status, 'disposed');
});
