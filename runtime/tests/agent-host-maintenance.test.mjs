import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { HarnessUpdates, compareVersions } from '../agent-host/lib/agents/harness-updates.js';
import { useInstalledClaudeSdk } from '../agent-host/lib/agents/claude-sdk.js';
import { requireResting } from '../agent-host/lib/agents/harness-maintenance.js';

const start = { backendId: 'codex', target: { kind: 'create', cwd: '/work' } };
const busy = { code: 'agent-busy' };
async function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'pua-maintenance-'));
  const opened = [], stopping = Promise.withResolvers(), proceed = Promise.withResolvers();
  const backend = id => ({
    id, descriptor: { label: id },
    detect: async () => ({ installed: true, version: '1.0.0' }),
    async open(target) {
      const ref = { backendId: id, sessionId: 's1' };
      const session = {
        ref, target, cwd: target.cwd, status: 'idle', capabilities: {},
        async history() { return [{ type: 'session.ready', sessionId: 's1', cwd: target.cwd, seq: 1 }]; },
        subscribe(fn) { this.emit = fn; return () => { this.emit = null; }; },
        async dispose() {
          if (this === opened[0]) {
            stopping.resolve();
            await proceed.promise;
          }
          this.status = 'disposed';
        },
      };
      opened.push(session);
      return session;
    },
  });
  const module = { codexBackend: backend('codex'), claudeBackend: backend('claude'), ACP_PRESETS: [] };
  const hub = new AgentHub({ dataRoot: root, load: async () => module });
  t.after(async () => {
    proceed.resolve();
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
  });
  const key = await hub.start(start);
  return { hub, module, key, opened, stopping, proceed };
}

test('maintenance refuses turns, unanswered approvals and queued inputs before touching a process', async t => {
  const { hub, key, opened } = await fixture(t);
  const session = opened[0];
  session.status = 'working';
  await assert.rejects(hub.install('codex', undefined, 'update', '2.0.0'), busy);
  await assert.rejects(hub.authBackend('codex', 'login'), busy);
  assert.ok(session.emit);
  session.status = 'idle';
  session.emit([{ type: 'pending.changed', items: [{ id: '1' }] }]);
  await assert.rejects(hub.install('codex', undefined, 'reload'), busy);
  assert.equal(hub.liveSessions()[0].key, key);
  const idle = { session, activity: { background: false }, commands: { busy: false }, asks: {list: () => []}, queue: [], pendingPermissions: new Map(), autoApprovedIds: new Set(), submissions: new Map() };
  for (const change of [
    { activity: { background: true } }, { commands: { busy: true } }, { asks: {list: () => ['query']} }, { activeTurn: 'turn' }, { queue: ['prompt'] }, { pendingPermissions: new Map([['q', {}]]) },
    { submissions: new Map([['id', { receipt: { state: 'received' } }]]) },
  ]) assert.throws(() => requireResting([{ ...idle, ...change }]), busy);
});

test('two windows share a reload, retain history and see the next event once, other agents can open', async t => {
  const { hub, key, opened, stopping, proceed } = await fixture(t);
  const first = [], second = [], progress = [];
  const observe = list => hub.attach(key, message => list.push(...(message.events ?? [message])));
  const before = observe(first);
  observe(second);
  const commands = createAgentCommands(hub, { push: event => progress.push(event) });
  const reload = () => commands['backend-reload']({ backend: 'codex' });
  const task = reload();
  await Promise.race([task, stopping.promise]);
  const joined = reload();
  await assert.rejects(hub.start(start), busy);
  await assert.rejects(hub.submit(key, { text: 'later', clientMessageId: 'c' }), busy);
  await assert.rejects(hub.install('codex', undefined, 'update', '2.0.0'), busy);
  await assert.rejects(hub.authBackend('codex', 'login'), busy);
  const state = await commands['backend-updates']({ backend: 'codex' });
  assert.equal(state.updates[0].maintenance, 'reload');
  assert.deepEqual(await commands['backend-updates']({ ifRevision: state.revision }), { revision: state.revision });
  await hub.start({ ...start, backendId: 'claude' });
  proceed.resolve();
  for (const result of await Promise.all([task, joined])) assert.equal(result.ok, true);
  assert.deepEqual(progress.map(event => event.stage), ['restoring', 'restoring', 'finished', 'finished']);
  assert.equal(progress[2].ok, true);
  assert.ok(progress[2].durationMs >= 0);
  assert.deepEqual(progress[2], progress[3]);
  assert.equal(opened.length, 3);
  assert.deepEqual(opened[2].target, { kind: 'resume', sessionId: 's1', cwd: '/work' });
  opened[2].emit([{ type: 'session.title', title: 'new title', source: 'auto' }]);
  for (const events of [first, second]) assert.deepEqual(events.map(e => e.type), ['session.status', 'session.title']);
  const after = hub.attach(key, () => {});
  assert.equal(before.instanceId, after.instanceId);
  assert.equal(after.events.filter(e => e.type === 'session.ready').length, 1);
  assert.notEqual(hub.maintenanceRevision, state.revision);
});

test('Codex blank threads without rollouts keep their public key after the first accepted prompt', async t => {
  const { hub, module, key, proceed } = await fixture(t);
  proceed.resolve();
  const backend = module.codexBackend, open = backend.open;
  backend.open = async target => {
    if (target.sessionId === 's1') throw Error('no rollout found for thread id s1');
    const next = await open(target);
    next.ref.sessionId = 's2';
    next.submit = async () => ({ accepted: true });
    return next;
  };
  await hub.install('codex', undefined, 'reload');
  await hub.submit(key, { text: 'first', clientMessageId: '1' });
  assert.equal(hub.attach(key, () => {}).sessionId, 's1');
  await hub.close(key);
  assert.equal(await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1', cwd: '/work' } }), key);
});

test('a failed runtime operation still restores idle sessions and releases its reservation', async t => {
  const { hub, module, key, opened, proceed } = await fixture(t);
  proceed.resolve();
  module.closeAllCodexHubs = async () => { throw Error('test failure'); };
  await assert.rejects(hub.install('codex', undefined, 'reload'), /test failure/);
  assert.equal(opened.length, 2);
  assert.equal(hub.attach(key, () => {}).status, 'idle');
  delete module.closeAllCodexHubs;
  assert.ok((await hub.install('codex', undefined, 'reload')).ok);
});

test('release checks share lookups, refuse an external npm replacement and never offer a downgrade', async t => {
  const updates = new HarnessUpdates();
  const row = { id: 'codex', executablePath: process.execPath, installed: true, version: '0.5.0' };
  const fetch = t.mock.method(globalThis, 'fetch', async () => Response.json({ version: '0.6.0' }));
  const args = [row, {}, tmpdir(), {}];
  const [a, b] = await Promise.all([updates.check(...args), updates.check(...args)]);
  assert.deepEqual(a, b);
  assert.deepEqual(a.info, { backend: 'codex', current: '0.5.0', latest: '0.6.0', source: 'external', available: true, canUpdate: false });
  await assert.rejects(updates.plan(...args, '0.6.0'), { code: 'update-unavailable' });
  row.version = '0.10.0';
  assert.equal((await updates.check(...args)).info.available, false);
  assert.equal(fetch.mock.callCount(), 1);
  assert.ok(compareVersions('1.0.0', '1.0.0-rc.4') > 0);
  assert.ok(compareVersions('1.0.0-rc.11', '1.0.0-rc.4') > 0);
  fetch.mock.mockImplementation(async () => { throw Error('offline'); });
  assert.equal((await updates.check(...args, true)).info.error, 'update-check-failed');
});


test('Claude SDK hot update uses the actual import-only entry and checks the confirmed release', async t => {
  const root = mkdtempSync(join(tmpdir(), 'pua-sdk-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const dir = join(root, 'claude-sdk/node_modules/@anthropic-ai/claude-agent-sdk');
  mkdirSync(dir, { recursive: true });
  const updates = new HarnessUpdates();
  t.mock.method(globalThis, 'fetch', async () => Response.json({ version: '2.0.0' }));
  let url;
  const module = { useClaudeSdkModule: value => { url = value; } };
  const write = version => {
    writeFileSync(join(dir, 'package.json'), JSON.stringify({ version, exports: { '.': { import: './sdk.mjs' } } }));
    writeFileSync(join(dir, 'sdk.mjs'), 'export const release = ' + JSON.stringify(version));
    useInstalledClaudeSdk(module, root);
  };
  write('1.0.0');
  assert.equal((await import(url)).release, '1.0.0');
  const args = [{ id: 'claude', installed: true }, module, root, {}];
  await assert.rejects(updates.plan(...args, '1.5.0'), { code: 'update-unavailable' });
  const plan = await updates.plan(...args, '2.0.0');
  assert.equal(plan.managed, true);
  write(plan.spec.version);
  assert.equal((await import(url)).release, '2.0.0');
  assert.equal((await updates.check(...args)).info.available, false);
});

test('verified release restores the entire plugin package set and excludes bundled and overridden installs', async () => {
  const updates = new HarnessUpdates();
  const row = { id: 'zcode', installed: false, install: { kind: 'npm-global' } };
  const plan = extra => updates.versions({ ...row, ...extra }, {}, '/unused', {}, '4.2.1-55', true);
  assert.deepEqual((await plan()).spec.packages, [
    { name: 'zcode-app-cli', version: '4.2.1-55' }, { name: 'zcode-acp-server', version: '0.118.3' },
  ]);
  await assert.rejects(plan({ features: { bundled: true } }), { code: 'unsupported' });
  await assert.rejects(plan({ overridePath: '/external' }), { code: 'unsupported' });
});

test('version selection validates exact registry releases for first installs, upgrades and downgrades', async t => {
  const root = mkdtempSync(join(tmpdir(), 'pua-versions-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const updates = new HarnessUpdates();
  const name = '@anthropic-ai/claude-agent-sdk';
  const versions = { '1.2.0': {}, '1.10.0': {}, '1.10.0-rc.1': {}, latest: {} };
  let attempts = 0;
  t.mock.method(globalThis, 'fetch', async url => {
    if (++attempts === 1) throw new TypeError('fetch failed', { cause: { code: 'ETIMEDOUT' } });
    const release = url.split('/').at(-1);
    if (release === name.replace('/', '%2F')) return Response.json({ name, versions });
    return Object.hasOwn(versions, release) ? Response.json({ name, version: release }) : new Response('', { status: 404 });
  });
  const row = { id: 'claude', installed: false, install: { kind: 'claude-sdk' } };
  const plan = v => updates.versions(row, {}, root, {}, v);
  assert.deepEqual((await plan()).versions, ['1.10.0', '1.2.0', '1.10.0-rc.1']);
  assert.equal(attempts, 2);
  assert.equal((await plan('1.2.0')).spec.version, '1.2.0');
  const dir = join(root, 'claude-sdk/node_modules/@anthropic-ai/claude-agent-sdk');
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'package.json'), JSON.stringify({ version: '1.3.0' }));
  row.installed = true;
  assert.equal((await plan('1.2.0')).current, '1.3.0');
  assert.equal((await plan('1.10.0')).spec.version, '1.10.0');
  for (const v of ['1.99.0', 'latest', '../bad', '1.2.0 --prefix=/tmp']) {
    await assert.rejects(plan(v), { code: 'invalid-version' });
  }
  row.overridePath = '/external';
  await assert.rejects(plan('1.2.0'), { code: 'unsupported' });
});

test('Host network changes preserve idle sessions and never restart an active turn', async t => {
  const { hub, key, opened, proceed } = await fixture(t);
  await hub.startNetwork();
  const request = { action: 'apply', settings: { mode: 'direct' } };
  opened[0].status = 'running';
  await assert.rejects(hub.network(request), busy);
  assert.equal(opened.length, 1);
  opened[0].status = 'idle';
  proceed.resolve();
  assert.equal((await hub.network(request)).status.mode, 'direct');
  assert.equal(opened[1].target.kind, 'resume');
  assert.equal(hub.attach(key, () => {}).status, 'idle');
});

test('permanent Codex loss resumes the thread without restarting the external daemon or submitting user input', async t => {
  const { hub, module, key, opened, proceed, stopping } = await fixture(t);
  module.closeAllCodexHubs = () => assert.fail('must leave other hubs intact');
  opened[0].needsReconnect = true;
  opened[0].emit([{ type: 'session.status', status: 'idle' }]);
  await stopping.promise;
  proceed.resolve();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(opened.length, 2);
  assert.equal(opened[1].target.sessionId, 's1');
  assert.equal(hub.attach(key, () => {}).status, 'idle');
  delete module.closeAllCodexHubs;
});
