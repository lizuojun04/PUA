import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { createAgentCommands as hostCommands, runAgentCommand as hostRun } from '../agent-host/lib/agents/commands.js';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/pua-bridge/lib/agents/commands.js';
import { AgentHub as BridgeHub } from '../bridge/pua-bridge/lib/agents/hub.js';

const tick = () => new Promise(resolve => setImmediate(resolve));
const ok = reply => { assert.equal(reply.ok, true, JSON.stringify(reply.error)); return reply.result; };

function makeBackendModule({
  claudeModes = [{ id: 'default', label: 'Default' }, { id: 'acceptEdits', label: 'Accept edits' }, { id: 'plan', label: 'Plan' }, { id: 'bypassPermissions', label: 'Bypass permissions' }],
  failClaudeBypass = false,
  codexModes = [{ id: 'read-only', label: 'Read only' }, { id: 'auto', label: 'Auto' }, { id: 'full-access', label: 'Full access' }],
  acpModes = null,
  acpCustomModes = [{ id: 'ask', label: 'Ask' }, { id: 'code', label: 'Code' }],
} = {}) {
  const sessions = [];
  const modeCalls = [];
  const permissionCalls = [];
  let next = 0;

  const makeBackend = (id, label, { modesList, failBypass = false, hasModes = true } = {}) => ({
    id,
    descriptor: { label },
    detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set();
      const pending = new Map();
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      let currentMode = modesList?.[0]?.id ?? 'default';
      const emit = batch => { for (const listener of listeners) listener(batch); };
      const session = {
        ref: { backendId: id, sessionId },
        cwd: target.cwd ?? '/work',
        status: 'idle',
        emit,
        parkPermission(request) {
          pending.set(request.requestId, request);
          session.status = 'requires-action';
          emit([{ type: 'permission.request', request }]);
        },
        capabilities: {
          native: {},
          permissions: {
            respond(requestId, decision) {
              permissionCalls.push([`${id}/${sessionId}`, requestId, decision]);
              pending.delete(requestId);
              if (pending.size === 0 && session.status === 'requires-action') session.status = 'running';
              emit([{ type: 'permission.settled', requestId, outcome: decision.kind }]);
            },
            pending: () => [...pending.values()],
          },
          questions: {
            respond(requestId, answers) {
              permissionCalls.push([`${id}/${sessionId}`, 'question', requestId, answers]);
              emit([{ type: 'question.settled', requestId }]);
            },
            cancel() {},
          },
          ...(hasModes ? {
            modes: {
              list: () => modesList,
              current: () => currentMode,
              async set(mode) {
                modeCalls.push([`${id}/${sessionId}`, mode]);
                if (failBypass && mode === 'bypassPermissions') {
                  throw new Error('--dangerously-skip-permissions cannot be used with root/sudo privileges');
                }
                if (mode === 'bad-mode' || mode === 'removed-mode') {
                  throw new Error(`unsupported mode ${mode}`);
                }
                currentMode = mode;
                emit([{ type: 'mode.changed', modeId: mode }]);
              },
            },
          } : {}),
        },
        history: async () => [{ type: 'session.ready', sessionId, cwd: target.cwd ?? '/work', model: 'm1', permissionMode: currentMode }],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  });

  const module = {
    claudeBackend: makeBackend('claude', 'Claude Code', { modesList: claudeModes, failBypass: failClaudeBypass }),
    codexBackend: makeBackend('codex', 'Codex', { modesList: codexModes }),
    ACP_PRESETS: [{ key: 'bare', label: 'Bare ACP' }, { key: 'custom', label: 'Custom ACP' }],
    createAcpBackend: spec => spec.key === 'bare'
      ? makeBackend('acp:bare', 'Bare ACP', { hasModes: acpModes !== null, modesList: acpModes ?? [] })
      : makeBackend(`acp:${spec.key}`, spec.label, { hasModes: true, modesList: acpCustomModes }),
    useClaudeSdkModule() {},
    closeAllCodexHubs() {},
  };
  return { sessions, modeCalls, permissionCalls, module };
}

for (const [variant, Hub, makeCommands, runCmd] of [
  ['agent-host', HostHub, hostCommands, hostRun],
  ['bridge', BridgeHub, bridgeCommands, bridgeRun],
]) {
  test(`${variant}: phone marker injects IS_SANDBOX=1 even when parent process UID is non-zero`, async t => {
    const saved = {
      DSH_GO_RUNTIME_ROOT: process.env.DSH_GO_RUNTIME_ROOT,
      DSH_GO_OHOS_NATIVE_LIBRARY_DIR: process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR,
      IS_SANDBOX: process.env.IS_SANDBOX,
    };
    const origGetuid = process.getuid;
    const root = mkdtempSync(join(tmpdir(), `perm-sandbox-${variant}-`));
    t.after(async () => {
      for (const [k, v] of Object.entries(saved)) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
      }
      Object.defineProperty(process, 'getuid', { value: origGetuid, configurable: true, writable: true });
      rmSync(root, { recursive: true, force: true });
    });

    delete process.env.DSH_GO_RUNTIME_ROOT;
    delete process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR;
    delete process.env.IS_SANDBOX;
    Object.defineProperty(process, 'getuid', { value: () => 10234, configurable: true, writable: true });
    const desktopHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, undefined);
    await desktopHub.dispose();

    process.env.DSH_GO_RUNTIME_ROOT = '/data/user/0/app/files/runtime';
    const phoneHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, '1');
    await phoneHub.dispose();

    process.env.IS_SANDBOX = '0';
    const preservedHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, '0');
    await preservedHub.dispose();
  });

  test(`${variant}: native bypass failure falls back to synthetic bypass, auto-approves tools silently, preserves questions and ExitPlanMode`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-synth-${variant}-`));
    const fake = makeBackendModule({ failClaudeBypass: true });
    const warnings = [];
    const hub = new Hub({ dataRoot: root, load: async () => fake.module, logger: { warn: msg => warnings.push(msg) }, peers: [] });
    const ops = makeCommands(hub);
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
    const session = fake.sessions[0];
    const clientEvents = [];
    const attachment = hub.attach(key, msg => { if (msg.op === 'events') clientEvents.push(...msg.events); });

    const modeReply = ok(await runCmd(ops, { op: 'mode', key, mode: 'bypassPermissions' }));
    assert.deepEqual(modeReply, { mode: 'bypassPermissions', synthetic: true });
    assert.ok(warnings.some(line => /synthetic bypass/.test(line)));
    assert.ok(clientEvents.some(e => e.type === 'mode.changed' && e.modeId === 'bypassPermissions' && e.synthetic === true));

    const caps = await hub.capabilities(key);
    assert.equal(caps.modes.current, 'bypassPermissions');
    assert.equal(caps.syntheticBypass, true);
    const view = await hub.view(key);
    assert.equal(view.syntheticBypass, true);
    assert.equal(view.capabilities.syntheticBypass, true);

    const beforeCount = clientEvents.length;
    session.parkPermission({ requestId: 'p-bash', toolName: 'Bash', command: 'ls', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    assert.deepEqual(fake.permissionCalls, [[key, 'p-bash', { kind: 'allow-once' }]]);
    assert.equal(clientEvents.length, beforeCount, 'auto-approved request and settlement must not flicker to clients');
    assert.deepEqual(hub.pendingAsks(key), []);

    session.parkPermission({ requestId: 'p-plan', toolName: 'ExitPlanMode', kind: 'plan', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.parkPermission({ requestId: 'p-ask', toolName: 'AskUserQuestion', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.emit([{ type: 'question.request', request: { requestId: 'q1', questions: [{ question: 'Proceed?', options: [{ label: 'Yes' }] }] } }]);
    assert.equal(fake.permissionCalls.length, 1, 'plan and question prompts were never auto-approved');
    const seenTypes = clientEvents.slice(beforeCount).map(e => `${e.type}:${e.request?.requestId}`);
    assert.deepEqual(seenTypes, ['permission.request:p-plan', 'permission.request:p-ask', 'question.request:q1']);

    const back = ok(await runCmd(ops, { op: 'mode', key, mode: 'default' }));
    assert.deepEqual(back, { mode: 'default' });
    assert.equal((await hub.capabilities(key)).syntheticBypass, undefined);
    assert.equal((await hub.capabilities(key)).modes.current, 'default');
    assert.ok(clientEvents.some(e => e.type === 'mode.changed' && e.modeId === 'default'));

    const bad = await runCmd(ops, { op: 'mode', key, mode: 'bad-mode' });
    assert.equal(bad.ok, false);

    const countBeforePrompt = clientEvents.length;
    session.parkPermission({ requestId: 'p-after', toolName: 'Edit', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    assert.equal(fake.permissionCalls.length, 1);
    assert.equal(clientEvents[countBeforePrompt].type, 'permission.request');
    assert.equal(clientEvents[countBeforePrompt].request.requestId, 'p-after');
    attachment.detach();
  });

  test(`${variant}: backends without bypass or without modes capability expose and support synthetic bypass cleanly`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-acp-${variant}-`));
    const fake = makeBackendModule();
    const hub = new Hub({ dataRoot: root, load: async () => fake.module });
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const customKey = await hub.start({ backendId: 'acp:custom', target: { kind: 'create', cwd: '/work' } });
    const customCaps = await hub.capabilities(customKey);
    assert.deepEqual(customCaps.modes.options.map(o => o.id), ['ask', 'code', 'bypassPermissions']);

    const bareKey = await hub.start({ backendId: 'acp:bare', target: { kind: 'create', cwd: '/work' } });
    const bareSession = fake.sessions.at(-1);
    const bareCaps = await hub.capabilities(bareKey);
    assert.deepEqual(bareCaps.modes.options.map(o => o.id), ['default', 'bypassPermissions']);
    assert.deepEqual(await hub.setMode(bareKey, 'default'), { mode: 'default' });
    assert.deepEqual(await hub.setMode(bareKey, 'bypassPermissions'), { mode: 'bypassPermissions', synthetic: true });
    bareSession.parkPermission({ requestId: 'p-bare', toolName: 'Shell', options: [{ id: 'allow-once', kind: 'allow-once' }] });
    assert.deepEqual(fake.permissionCalls, [[bareKey, 'p-bare', { kind: 'allow-once' }]]);
    assert.deepEqual(await hub.setMode(bareKey, 'default'), { mode: 'default' });
    await assert.rejects(hub.setMode(bareKey, 'plan'), { code: 'unsupported' });
  });

  test(`${variant}: switching to bypass immediately settles parked tool permissions while keeping questions and plan approvals`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-settle-${variant}-`));
    const fake = makeBackendModule({ failClaudeBypass: false });
    const hub = new Hub({ dataRoot: root, load: async () => fake.module, peers: [] });
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
    const session = fake.sessions[0];
    const events = [];
    hub.attach(key, msg => { if (msg.op === 'events') events.push(...msg.events); });

    session.parkPermission({ requestId: 'p1', toolName: 'Bash', command: 'npm test', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.parkPermission({ requestId: 'p2', toolName: 'Write', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.parkPermission({ requestId: 'p-plan', toolName: 'ExitPlanMode', kind: 'plan', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.emit([{ type: 'question.request', request: { requestId: 'q-keep', questions: [{ question: 'Pick one', options: [{ label: 'A' }] }] } }]);

    const res = await hub.setMode(key, 'bypassPermissions');
    assert.deepEqual(res, { mode: 'bypassPermissions' });
    assert.deepEqual(fake.permissionCalls, [
      [key, 'p1', { kind: 'allow-once' }],
      [key, 'p2', { kind: 'allow-once' }],
    ]);
    const settledIds = events.filter(e => e.type === 'permission.settled').map(e => e.requestId);
    assert.deepEqual(settledIds, ['p1', 'p2']);
    const remainingAsks = hub.pendingAsks(key).map(a => a.id);
    assert.deepEqual(remainingAsks, ['p-plan', 'q-keep']);
  });

  test(`${variant}: delayed system/init (session.ready with default) does not stomp desiredMode`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-init-${variant}-`));
    const fake = makeBackendModule({ failClaudeBypass: false });
    const hub = new Hub({ dataRoot: root, load: async () => fake.module });
    const ops = makeCommands(hub);
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const opened = ok(await runCmd(ops, { op: 'open', backend: 'claude', target: { kind: 'create', cwd: '/work' }, mode: 'bypassPermissions' }));
    const key = opened.key;
    const session = fake.sessions[0];
    const events = [];
    hub.attach(key, msg => { if (msg.op === 'events') events.push(...msg.events); });
    const callsBefore = fake.modeCalls.length;

    session.emit([{ type: 'session.ready', sessionId: session.ref.sessionId, cwd: '/work', model: 'sonnet', permissionMode: 'default' }]);
    await tick();

    const ready = events.find(e => e.type === 'session.ready');
    assert.equal(ready.permissionMode, 'bypassPermissions');
    assert.equal((await hub.capabilities(key)).modes.current, 'bypassPermissions');
    assert.ok(fake.modeCalls.slice(callsBefore).some(([, m]) => m === 'bypassPermissions'), 'native mode reconciled after stale session.ready');

    session.parkPermission({ requestId: 'p-after-init', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }] });
    assert.deepEqual(fake.permissionCalls, [[key, 'p-after-init', { kind: 'allow-once' }]]);
  });

  test(`${variant}: session mode persists across close, hub restart, resume, and idle session eviction`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-persist-${variant}-`));
    const fake1 = makeBackendModule({ failClaudeBypass: true });
    const hub1 = new Hub({ dataRoot: root, maxLive: 1, load: async () => fake1.module, peers: [] });
    t.after(async () => { await hub1.dispose().catch(() => {}); rmSync(root, { recursive: true, force: true }); });

    const key = await hub1.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
    await hub1.setMode(key, 'bypassPermissions');
    await hub1.close(key);
    await hub1.dispose();

    const fake2 = makeBackendModule({ failClaudeBypass: true });
    const hub2 = new Hub({ dataRoot: root, maxLive: 1, load: async () => fake2.module, peers: [] });
    t.after(async () => { await hub2.dispose().catch(() => {}); });

    const resumedKey = await hub2.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: '/work' } });
    assert.equal(resumedKey, key);
    const caps = await hub2.capabilities(resumedKey);
    assert.equal(caps.modes.current, 'bypassPermissions');
    assert.equal(caps.syntheticBypass, true);
    fake2.sessions[0].parkPermission({ requestId: 'p-resumed', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }] });
    assert.deepEqual(fake2.permissionCalls, [[key, 'p-resumed', { kind: 'allow-once' }]]);

    fake2.sessions[0].status = 'idle';
    await hub2.start({backendId:'codex',target:{kind:'create',cwd:'/work'}});
    assert.equal(hub2.liveSessions().some(s => s.key === key), false, 'claude seat evicted under maxLive=1');
    await hub2.start({backendId:'claude',target:{kind:'resume',sessionId:'s1',cwd:'/work'}});
    assert.equal((await hub2.capabilities(key)).modes.current, 'bypassPermissions');

    await hub2.close(key);
    await hub2.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: '/work' }, mode: 'plan' });
    assert.equal((await hub2.capabilities(key)).modes.current, 'plan');
    assert.equal((await hub2.capabilities(key)).syntheticBypass, undefined);

    await hub2.close(key);
    await hub2.dispose();
    const { writeFileSync } = await import('node:fs');
    writeFileSync(join(root, 'session-modes.json'), JSON.stringify({ [key]: { mode: 'removed-mode' } }));
    const staleWarnings = [];
    const fake3 = makeBackendModule();
    const hub3 = new Hub({ dataRoot: root, maxLive: 2, load: async () => fake3.module, logger: { warn: m => staleWarnings.push(m) } });
    t.after(async () => { await hub3.dispose().catch(() => {}); });
    const recoveredKey = await hub3.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: '/work' } });
    assert.equal(recoveredKey, key);
    assert.ok(staleWarnings.some(m => /did not take saved mode removed-mode/.test(m)));
  });
}

test('AgentHub guards synthetic bypass on permissions capability and cleans autoApprovedIds on async respond failure', async t => {
  const root = mkdtempSync(join(tmpdir(), 'perm-guards-'));
  let asyncFailSession;
  const makeNoPermBackend = (id, withFailingModes) => ({
    id, descriptor: { label: id }, detect: async () => ({ installed: true }),
    async open(target) {
      return {
        ref: { backendId: id, sessionId: 's1' }, cwd: target.cwd ?? '/work', status: 'idle',
        capabilities: {
          native: {},
          ...(withFailingModes ? { modes: { list: () => [{ id: 'default', label: 'Default' }], current: () => 'default', set: async () => { throw new Error('native bypass refused'); } } } : {}),
        },
        history: async () => [], subscribe: () => () => {}, submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
    },
  });
  const asyncRejectBackend = {
    id: 'acp:async', descriptor: { label: 'Async ACP' }, detect: async () => ({ installed: true }),
    async open(target) {
      const listeners = new Set();
      const emit = batch => { for (const l of listeners) l(batch); };
      asyncFailSession = {
        ref: { backendId: 'acp:async', sessionId: 's1' }, cwd: target.cwd ?? '/work', status: 'idle', emit,
        capabilities: {
          native: {},
          permissions: { respond: () => Promise.reject(new Error('rpc closed')) },
        },
        history: async () => [], subscribe(l) { listeners.add(l); return () => listeners.delete(l); },
        submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
      return asyncFailSession;
    },
  };
  const hub = new HostHub({
    dataRoot: root,
    load: async () => ({
      claudeBackend: makeNoPermBackend('claude', true),
      codexBackend: makeNoPermBackend('codex', false),
      ACP_PRESETS: [{ key: 'async', label: 'Async ACP' }],
      createAcpBackend: () => asyncRejectBackend,
      useClaudeSdkModule() {}, closeAllCodexHubs() {},
    }),
  });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

  const kClaude = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
  await assert.rejects(hub.setMode(kClaude, 'bypassPermissions'), /native bypass refused/);
  const kCodex = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
  await assert.rejects(hub.setMode(kCodex, 'bypassPermissions'), { code: 'unsupported' });

  const kAsync = await hub.start({ backendId: 'acp:async', target: { kind: 'create', cwd: '/work' } });
  await hub.setMode(kAsync, 'bypassPermissions');
  const seen = [];
  hub.attach(kAsync, msg => { if (msg.op === 'events') seen.push(...msg.events); });
  asyncFailSession.emit([{ type: 'permission.request', request: { requestId: 'p-async', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }] } }]);
  await tick();
  asyncFailSession.emit([{ type: 'permission.settled', requestId: 'p-async', outcome: 'cancelled' }]);
  assert.ok(seen.some(e => e.type === 'permission.settled' && e.requestId === 'p-async'));
});

test('runtime/agent-host and runtime/bridge/pua-bridge stay in byte-level parity for shared agents and hive files', () => {
  const hostRoot = new URL('../agent-host/lib/', import.meta.url);
  const bridgeRoot = new URL('../bridge/pua-bridge/lib/', import.meta.url);
  const hostOnly = new Set(['dsh-ask-mcp.js']);
  const bridgeOnly = new Set(['link.js', 'remote.js', 'dsh-mcp-source.js']);
  const allowedDiff = new Set(['dsh-ask.js', 'routes.js']);

  for (const subdir of ['agents', 'hive']) {
    const hostFiles = new Set(readdirSync(new URL(subdir, hostRoot)).filter(f => f.endsWith('.js')));
    const bridgeFiles = new Set(readdirSync(new URL(subdir, bridgeRoot)).filter(f => f.endsWith('.js')));
    for (const file of hostFiles) {
      if (subdir === 'agents' && hostOnly.has(file)) continue;
      assert.ok(bridgeFiles.has(file), `missing in bridge/lib/${subdir}: ${file}`);
      if (subdir === 'agents' && allowedDiff.has(file)) continue;
      assert.equal(
        readFileSync(new URL(`${subdir}/${file}`, hostRoot), 'utf8'),
        readFileSync(new URL(`${subdir}/${file}`, bridgeRoot), 'utf8'),
        `drift between agent-host and bridge in lib/${subdir}/${file}`,
      );
    }
    for (const file of bridgeFiles) {
      if (subdir === 'agents' && bridgeOnly.has(file)) continue;
      assert.ok(hostFiles.has(file), `missing in agent-host/lib/${subdir}: ${file}`);
    }
  }
});
