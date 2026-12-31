import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const MINUTE = 60_000;
const settle = () => new Promise(resolve => setImmediate(resolve));
const markers = ['DSH_GO_RUNTIME_ROOT', 'IS_SANDBOX'];
const open = hub => hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/settings-fixture' } });

function fixture(t, Hub, commandOf, { phone = false, status = 'running', capabilities = {} } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-settings-'));
  const hubs = [], sessions = [];
  let loads = 0;
  const backend = {
    id: 'codex', async open() {
      const id = `s${sessions.length + 1}`;
      let listener;
      const session = {
        ref: { backendId: 'codex', sessionId: id }, cwd: '/settings-fixture', status, capabilities,
        history: async () => [],
        subscribe(receive) { listener = receive; return () => { listener = undefined; }; },
        emitStatus(next) { session.status = next; listener?.([{ type: 'session.status', status: next }]); },
        async dispose() { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  };
  const restart = () => {
    const saved = markers.map(name => process.env[name]);
    for (const name of markers) delete process.env[name];
    if (phone) process.env.DSH_GO_RUNTIME_ROOT = '/fixture-phone';
    let hub;
    try {
      hub = new Hub({ dataRoot: root, load: async () => {
        loads++;
        return { claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [] };
      } });
    } finally {
      markers.forEach((name, i) => {
        if (saved[i] === undefined) delete process.env[name]; else process.env[name] = saved[i];
      });
    }
    hubs.push(hub);
    const command = commandOf(hub);
    return { hub, command, call: update => command({ op: 'settings', ...update }) };
  };
  t.after(async () => { for (const hub of hubs) await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { ...restart(), restart, sessions, root, loads: () => loads };
}

function value(reply) {
  assert.equal(reply.ok, true, JSON.stringify(reply.error));
  return reply.result;
}

for (const [name, path] of [['host', '../agent-host/lib/agents/'], ['bridge', '../bridge/pua-bridge/lib/agents/']]) {
  const [{ AgentHub }, { createAgentCommands, runAgentCommand }, { watchAgent }] = await Promise.all([
    import(new URL(`${path}hub.js`, import.meta.url)), import(new URL(`${path}commands.js`, import.meta.url)),
    import(new URL(`${path}watch.js`, import.meta.url)),
  ]);
  const commandOf = hub => {
    const commands = createAgentCommands(hub);
    return message => runAgentCommand(commands, message);
  };
  test(`${name}: expose the current model's native effort default independently of a user override`, async t => {
    const capabilities = {
      models: { current: () => ({ model: 'm' }), list: async () => [{ id: 'm' }] },
      effort: {
        levels: () => [{ id: 'low' }, { id: 'high' }],
        forModel: ref => ({ defaultEffort: ref.model === 'm' ? 'high' : undefined }),
        current: () => 'low',
      },
    };
    const { hub } = fixture(t, AgentHub, commandOf, { capabilities });
    const key = await open(hub);
    const { effort } = await hub.capabilities(key);
    assert.equal(effort.defaultEffort, 'high');
    assert.equal(effort.current, 'low');
    delete capabilities.effort.forModel;
    assert.equal(Object.hasOwn((await hub.capabilities(key)).effort, 'defaultEffort'), false);
  });
  test(`${name}: automatic Host handover requires no readers, work or pending feed attachment`, async t => {
    const { hub, sessions } = fixture(t, AgentHub, commandOf, { status: 'idle' });
    const key = await open(hub);
    assert.equal(hub.canRestart, true);
    const first = hub.attach(key, () => {}), second = hub.attach(key, () => {});
    first.detach();
    assert.equal(hub.canRestart, false);
    sessions[0].emitStatus('running');
    second.detach();
    assert.equal(hub.canRestart, false);
    sessions[0].emitStatus('requires-action');
    assert.equal(hub.canRestart, false);
    sessions[0].emitStatus('idle');
    assert.equal(hub.canRestart, true);
    await hub.view(key);
    assert.equal(hub.canRestart, false);
  });
  for (const phone of [false, true]) test(`${name}: settings expose ${phone ? 'phone' : 'computer'} defaults without loading a backend`, async t => {
    const f = fixture(t, AgentHub, commandOf, { phone });
    assert.deepEqual(value(await f.call()), { idleMinutes: phone ? 10 : 30, maxLive: phone ? 2 : 4, phone });
    assert.equal(f.loads(), 0);
  });

  test(`${name}: partial setting writes serialize and survive a new hub`, async t => {
    const f = fixture(t, AgentHub, commandOf);
    const [idle, limit] = await Promise.all([f.call({ idleMinutes: 5 }), f.call({ maxLive: 8 })]);
    assert.deepEqual(value(idle), { idleMinutes: 5, maxLive: 4, phone: false });
    assert.deepEqual(value(limit), { idleMinutes: 5, maxLive: 8, phone: false });
    assert.deepEqual(value(await f.call({ idleMinutes: 60 })), { idleMinutes: 60, maxLive: 8, phone: false });
    await f.hub.dispose();
    assert.deepEqual(value(await f.restart().call()), { idleMinutes: 60, maxLive: 8, phone: false });
    assert.equal(f.loads(), 0);
  });

  test(`${name}: settings reject invalid boundary values without partially changing the other field`, async t => {
    const f = fixture(t, AgentHub, commandOf);
    value(await f.call({ idleMinutes: 10, maxLive: 2 }));
    for (const idleMinutes of [1, '5']) {
      assert.equal((await f.call({ idleMinutes, maxLive: 3 })).error?.code, 'bad-request');
    }
    for (const maxLive of [0, -1, 1.5, Number.MAX_SAFE_INTEGER + 1]) {
      assert.equal((await f.call({ idleMinutes: 30, maxLive })).error?.code, 'bad-request');
    }
    assert.deepEqual(value(await f.call()), { idleMinutes: 10, maxLive: 2, phone: false });
    assert.deepEqual(value(await f.restart().call()), { idleMinutes: 10, maxLive: 2, phone: false });
  });

  test(`${name}: admission loads a saved limit and changing it does not close existing busy sessions`, async t => {
    const f = fixture(t, AgentHub, commandOf);
    value(await f.call({ maxLive: 1 }));
    await f.hub.dispose();
    const next = f.restart();
    await open(next.hub);
    await assert.rejects(open(next.hub), { code: 'too-many-sessions' });
    value(await next.call({ maxLive: 2 }));
    await open(next.hub);
    value(await next.call({ maxLive: 1 }));
    assert.equal(next.hub.liveSessions().length, 2);
    assert(f.sessions.every(session => session.status === 'running'));
    await assert.rejects(open(next.hub), { code: 'too-many-sessions' });
  });

  test(`${name}: reducing a larger limit evicts the oldest idle sessions and waits for readers`, async t => {
    const f = fixture(t, AgentHub, commandOf, { status: 'idle' });
    value(await f.call({ maxLive: 16 }));
    const keys = [];
    for (let i = 0; i < 10; i++) keys.push(await open(f.hub));
    const first = f.hub.attach(keys[0], () => {});
    const second = f.hub.attach(keys[1], () => {});
    value(await f.call({ maxLive: 3 }));
    assert.deepEqual(new Set(f.hub.liveSessions().map(s => s.key)), new Set([keys[0], keys[1], keys[9]]));
    value(await f.call({ maxLive: 1 }));
    assert.equal(f.hub.liveSessions().length, 2);
    first.detach();
    assert.deepEqual(f.hub.liveSessions().map(s => s.key), [keys[1]]);
    second.detach();
  });

  test(`${name}: a changed idle interval applies to existing unobserved sessions`, async t => {
    t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: 0 });
    const f = fixture(t, AgentHub, commandOf, { status: 'idle' });
    await open(f.hub);
    const watched = f.hub.attach(await open(f.hub), () => {});
    value(await f.call({ idleMinutes: 5 }));
    t.mock.timers.tick(4 * MINUTE);
    await settle();
    assert.equal(f.sessions[0].status, 'idle');
    t.mock.timers.tick(2 * MINUTE);
    await settle();
    assert.equal(f.sessions[0].status, 'disposed');
    assert.equal(f.sessions[1].status, 'idle');
    watched.detach();
    t.mock.timers.tick(6 * MINUTE);
    await settle();
    assert.equal(f.sessions[1].status, 'disposed');
  });

  test(`${name}: zero idle protects an in-flight attachment and waits only for the last observer`, async t => {
    const listing = Promise.withResolvers(), entered = Promise.withResolvers();
    const f = fixture(t, AgentHub, commandOf, { status: 'idle', capabilities: {
      models: { current: () => ({ model: 'fixture' }), list: () => { entered.resolve(); return listing.promise; } },
    } });
    t.after(() => listing.resolve([]));
    const opening = f.command({ op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/settings-fixture' } });
    await entered.promise;
    const watchedKey = await open(f.hub);
    const first = f.hub.attach(watchedKey, () => {}), last = f.hub.attach(watchedKey, () => {});
    const busyKey = await open(f.hub);
    f.sessions[2].emitStatus('running');
    value(await f.call({ idleMinutes: 0 }));
    assert.equal(f.sessions[0].status, 'idle');
    listing.resolve([]);
    const watch = watchAgent(f.hub, value(await opening).key);
    await watch.next();
    await watch.return();
    assert.equal(f.sessions[0].status, 'disposed');
    assert.deepEqual(f.hub.liveSessions().map(live => live.key).sort(), [busyKey, watchedKey].sort());
    first.detach();
    assert.equal(f.sessions[1].status, 'idle');
    last.detach();
    assert.equal(f.sessions[1].status, 'disposed', 'the final detach applies zero immediately');
    assert.deepEqual(f.hub.liveSessions().map(live => live.key), [busyKey]);
  });

  test(`${name}: zero idle allows a running unary open to become idle before watch`, async t => {
    const f = fixture(t, AgentHub, commandOf);
    value(await f.call({ idleMinutes: 0 }));
    const opened = value(await f.command({ op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/settings-fixture' } }));
    f.sessions[0].emitStatus('requires-action');
    assert.equal(f.hub.liveSessions().length, 1);
    f.sessions[0].emitStatus('idle');
    assert.equal(f.sessions[0].status, 'idle');
    const watch = watchAgent(f.hub, opened.key);
    assert.equal((await watch.next()).done, false);
    await watch.return();
    assert.equal(f.sessions[0].status, 'disposed');
  });

  test(`${name}: a saved zero policy allows the first attachment and reaps abandoned opens`, async t => {
    const f = fixture(t, AgentHub, commandOf, { status: 'idle' });
    value(await f.call({ idleMinutes: 0 }));
    await f.hub.dispose();
    const restarted = f.restart();
    t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 100 });
    const reply = await restarted.command({ op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/settings-fixture' } });
    assert.ok(value(reply).key);
    assert.equal(f.sessions[0].status, 'idle');
    t.mock.timers.tick(16000);
    assert.equal(f.sessions[0].status, 'disposed');
    assert.deepEqual(restarted.hub.liveSessions(), []);
  });

  test(`${name}: zero idle also observes a submit refusal without a backend status event`, async t => {
    const f = fixture(t, AgentHub, commandOf, { status: 'idle' });
    const key = await open(f.hub), watcher = f.hub.attach(key, () => {});
    value(await f.call({ idleMinutes: 0 }));
    const entered = Promise.withResolvers(), prepared = Promise.withResolvers();
    t.after(() => prepared.resolve());
    f.sessions[0].submit = async () => {
      f.sessions[0].status = 'running';
      entered.resolve();
      await prepared.promise;
      f.sessions[0].status = 'idle';
      return { accepted: false, reason: 'synthetic preparation failure', dropped: true };
    };
    const submission = f.hub.submit(key, { text: 'fixture', clientMessageId: 'preparation-refusal' });
    await entered.promise;
    watcher.detach();
    assert.equal(f.hub.liveSessions().length, 1);
    prepared.resolve();
    assert.equal((await submission).accepted, false);
    assert.equal(f.sessions[0].status, 'disposed');
    assert.deepEqual(f.hub.liveSessions(), []);
  });

  test(`${name}: a failed settings save does not change the live policy and a later save can succeed`, async t => {
    const f = fixture(t, AgentHub, commandOf);
    assert.equal(value(await f.call()).maxLive, 4);
    rmSync(f.root, { recursive: true });
    writeFileSync(f.root, 'not a directory');
    try {
      assert.equal((await f.call({ maxLive: 1 })).ok, false);
      assert.equal(value(await f.call()).maxLive, 4);
    } finally {
      rmSync(f.root);
      mkdirSync(f.root);
    }
    assert.equal(value(await f.call({ maxLive: 1 })).maxLive, 1);
  });
}
