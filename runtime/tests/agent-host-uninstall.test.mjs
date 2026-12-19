// Private host directories only. npm operates offline in the fixture prefix.
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { test } from 'node:test';
import { uninstallPlan } from '../agent-host/lib/agents/agent-uninstall.js';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands, runAgentCommand } from '../bridge/dsh-go-bridge/lib/agents/commands.js';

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
