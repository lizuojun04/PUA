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
      ? makeBackend('bare', 'Bare ACP', { hasModes: acpModes !== null, modesList: acpModes ?? [] })
      : makeBackend(spec.key, spec.label, { hasModes: true, modesList: acpCustomModes }),
    useClaudeSdkModule() {},
    closeAllCodexHubs() {},
  };
  return { sessions, modeCalls, permissionCalls, module };
}

for (const [variant, Hub, makeCommands, runCmd] of [
  ['agent-host', HostHub, hostCommands, hostRun],
  ['bridge', BridgeHub, bridgeCommands, bridgeRun],
]) {
  test(`${variant}: Host never rewrites the calling process sandbox environment`, async t => {
    const saved = {
      DSH_GO_RUNTIME_ROOT: process.env.DSH_GO_RUNTIME_ROOT,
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
    delete process.env.IS_SANDBOX;
    Object.defineProperty(process, 'getuid', { value: () => 10234, configurable: true, writable: true });
    const desktopHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, undefined);
    await desktopHub.dispose();

    process.env.DSH_GO_RUNTIME_ROOT = '/data/user/0/app/files/runtime';
    const phoneHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, undefined);
    await phoneHub.dispose();

    process.env.IS_SANDBOX = '0';
    const preservedHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, '0');
    await preservedHub.dispose();
  });

  test(variant + ': the host respects native modes, including failed changes and outstanding approvals', async t => {
    const root = mkdtempSync(join(tmpdir(), 'perm-'));
    const fake = makeBackendModule({failClaudeBypass:true});
    const hub = new Hub({dataRoot:root, load:async()=>fake.module});
    t.after(async () => { await hub.dispose(); rmSync(root,{recursive:true,force:true}); });
    const start = (backendId, sessionId) => hub.start({backendId,target:{kind:sessionId?'resume':'create',sessionId,cwd:'/work'}});
    const key = await hub.start({backendId:'claude',mode:'default',target:{kind:'create',cwd:'/work'}});
    const session = fake.sessions[0];
    const events = [];
    hub.attach(key, msg => events.push(...msg.events ?? []));
    session.parkPermission({ requestId:'ask', toolName:'Shell', options:[{ id:'allow-once', kind:'allow-once' }] });
    const reply = await runCmd(makeCommands(hub), {op:'mode', key, mode:'bypassPermissions'});
    assert.equal(reply.ok, false);
    assert.match(reply.error.message, /root/);
    assert.equal((await hub.capabilities(key)).modes.current,'default');
    assert.ok(events.some(e => e.type === 'permission.request'));
    assert.deepEqual(await hub.setMode(key,'plan'), {mode:'plan'});
    assert.deepEqual(fake.permissionCalls, []);
    assert.equal(session.capabilities.permissions.pending().length,1);
    const custom = await start('custom');
    assert.deepEqual((await hub.capabilities(custom)).modes.options.map(o=>o.id), ['ask','code']);
    await assert.rejects(hub.setMode(custom,'bypassPermissions'),{code:'unsupported'});
    const bare = await start('bare');
    assert.equal((await hub.capabilities(bare)).modes, null);
    await assert.rejects(hub.setMode(bare,'default'),{code:'unsupported'});
    const key2 = await start('codex');
    await hub.setMode(key2,'full-access');
    await hub.close(key2);
    const resumed = await start('codex',key2.split('/')[1]);
    assert.equal((await hub.capabilities(resumed)).modes.current,'read-only');
    assert.equal(fake.modeCalls.length,3);
  });
}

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
