import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { test } from 'node:test';
import { uninstallPlan } from '../agent-host/lib/agents/agent-uninstall.js';
import { AgentHub } from '../bridge/pua-bridge/lib/agents/hub.js';
import { createAgentCommands, runAgentCommand } from '../bridge/pua-bridge/lib/agents/commands.js';

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'agent-remove-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  return root;
}

test('owner can remove just the Claude SDK, never a live session or a client-supplied path', async t => {
  const dataRoot = fixture(t);
  const sdk = join(dataRoot, 'claude-sdk/node_modules/@anthropic-ai/claude-agent-sdk');
  mkdirSync(sdk, { recursive: true });
  writeFileSync(join(sdk, 'package.json'), '{"version":"1.0.0"}');
  const keep = join(dataRoot, 'model-channels.json');
  writeFileSync(keep, '{}');
  let loaded;
  const backend = {
    id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: Boolean(loaded) }),
    open: async () => ({
      ref: { backendId: 'claude', sessionId: 'one' }, cwd: dataRoot, status: 'idle',
      capabilities: {}, history: async () => [], subscribe: () => () => {}, dispose: async () => {},
    }),
  };
  const hub = new AgentHub({ dataRoot, load: async () => ({
    claudeBackend: backend, codexBackend: { ...backend, id: 'codex' }, ACP_PRESETS: [],
    useClaudeSdkModule(url) { loaded = url; },
  }) });
  t.after(() => hub.dispose());
  const commands = createAgentCommands(hub);
  const remove = (target, backend = 'claude') => runAgentCommand(commands, { op: 'uninstall', backend, target });
  const row = (await hub.list())[0];
  assert.equal(row.uninstallTarget, 'Claude Agent SDK');
  assert.equal(row.installed, true);
  assert.equal(row.enabled, true);
  await hub.state.preferences({defaultAgent:'claude'});
  await commands['backend-enabled']({backend:'claude',enabled:false});
  const disabled = (await hub.list())[0];
  assert.equal(disabled.status, 'disabled');
  assert.equal(disabled.resumable, false);
  assert.equal(disabled.uninstallTarget, row.uninstallTarget);
  assert.equal((await hub.state.preferences()).defaultAgent, null);
  assert.equal(existsSync(sdk), true);
  await commands['backend-enabled']({backend:'claude',enabled:true});
  assert.equal((await hub.list())[0].installed, true);
  assert.equal((await remove(keep)).error.code, 'uninstall-unavailable');
  assert.equal((await remove(keep, 'acp:custom-random')).error.code, 'unsupported');
  const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: dataRoot } });
  assert.equal((await remove(row.uninstallTarget)).error.code, 'agent-busy');
  assert.ok(existsSync(sdk));
  await hub.close(key);
  assert.deepEqual(await remove(row.uninstallTarget), { ok: true, result: { removed: true } });
  assert.equal(existsSync(sdk), false);
  const after = (await hub.list())[0];
  assert.equal(after.installed, false);
  assert.equal(after.uninstallTarget, undefined);
  assert.equal(after.install.kind, 'claude-sdk');
  assert.equal(readFileSync(keep, 'utf8'), '{}');
});

test('phone package removal is scoped to Codex or the two Pi packages', { skip: process.platform === 'win32' }, async t => {
  const prefix = fixture(t);
  const modules = join(prefix, 'lib/node_modules');
  for (const name of ['@openai/codex', '@earendil-works/pi-coding-agent', 'pi-acp', 'keep-me']) {
    const dir = join(modules, name);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, 'package.json'), JSON.stringify({ name, version: '1.0.0' }));
  }
  const plan = id => uninstallPlan(id, prefix, prefix);
  assert.equal(uninstallPlan('codex', prefix, null), undefined);
  assert.equal(plan('acp:custom-pi'), undefined);
  assert.equal(plan('codex').target, '@openai/codex');
  await plan('codex').remove(AbortSignal.timeout(15000));
  assert.equal(plan('codex'), undefined);
  assert.equal(plan('acp:pi').target, '@earendil-works/pi-coding-agent, pi-acp');
  await plan('acp:pi').remove(AbortSignal.timeout(15000));
  assert.equal(plan('acp:pi'), undefined);
  assert.ok(existsSync(join(modules, 'keep-me/package.json')));
});

test('agy removal leaves other executables alone', async t => {
  const prefix = fixture(t);
  mkdirSync(join(prefix, 'bin'));
  for (const file of ['agy', 'claude']) writeFileSync(join(prefix, 'bin', file), '');
  await uninstallPlan('acp:agy', prefix, prefix).remove();
  assert.equal(existsSync(join(prefix, 'bin/agy')), false);
  assert.ok(existsSync(join(prefix, 'bin/claude')));
});

test('every shipped ACP preset has a distribution and OpenCode removal is scoped to its managed package', async t => {
  const { bundledHarnesses } = await import('../agent-host/lib/agents/harness-registry.js');
  const { installationOf } = await import('../agent-host/lib/agents/agent-install.js');
  const module = await bundledHarnesses();
  const keys = module.ACP_PRESETS.map(preset => preset.key).sort();
  assert.deepEqual(keys, ['agy','kimi','opencode','pi','zcode']);
  for (const key of keys) assert.ok(installationOf('acp:' + key, module), key);
  const root = fixture(t);
  const id = 'acp:opencode';
  const spec = installationOf(id, module);
  assert.deepEqual(spec.packages, [{ name:'opencode-ai', version:spec.version }]);
  assert.equal(uninstallPlan(id, root, root), undefined);
  const dir = join(root, 'lib/node_modules/opencode-ai');
  mkdirSync(dir, {recursive:true});
  writeFileSync(join(dir, 'package.json'), JSON.stringify(spec.packages[0]));
  assert.equal(uninstallPlan(id, root, root).target, 'opencode-ai');
});

test('a disabled agent whose executable disappeared can be reinstalled without launching it during discovery', async t => {
  const dataRoot = fixture(t);
  const hub = new AgentHub({ dataRoot, load: async () => ({
    ACP_PRESETS:[{key:'opencode', command:'opencode'}],
    createAcpBackend: () => ({id:'acp:opencode', descriptor:{label:'OpenCode'},
      detect: async () => assert.fail('disabled executable must not be started by a scan')}),
    locateExecutable: () => undefined,
  }) });
  t.after(() => hub.dispose());
  await hub.setBackendEnabled('acp:opencode', false);
  const [row] = await hub.list({refresh:true});
  assert.equal(row.enabled, false);
  assert.equal(row.installed, false);
  assert.equal(row.install.kind, 'npm-global');
  assert.equal(row.versioned, true);
  await assert.rejects(hub.install(row.id, undefined, 'reload'), { code:'agent-disabled' });
});
