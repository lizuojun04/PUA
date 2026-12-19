import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { installationOf } from '../bridge/dsh-go-bridge/lib/agents/agent-install.js';
import { resolveAcpChannelEnv, syncAcpChannelFiles } from '../bridge/dsh-go-bridge/lib/agents/acp-env.js';
import { targetIdsOf } from '../bridge/dsh-go-bridge/lib/agents/channels.js';

test('Kimi and ZCode are optional pinned packages with independent channel targets', () => {
  const ids = ['acp:kimi', 'acp:zcode'];
  assert.deepEqual(targetIdsOf(new Map(ids.map(id => [id, {}]))), ids);
  const installs = ids.map(id => installationOf(id));
  assert.deepEqual(installs.map(spec => spec.packages.map(p => p.name)), [
    ['@moonshot-ai/kimi-code'], ['zcode-app-cli', 'zcode-acp-server'],
  ]);
  for (const spec of installs) {
    assert.equal(spec.kind, 'npm-global');
    for (const pkg of spec.packages) assert.match(pkg.version, /^\d+\.\d+\.\d+(-\d+)?$/);
  }
});

test('ZCode unbind keeps sessions and gateway routes never inject an upstream key', t => {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-channels-'));
  t.after(() => rmSync(dataRoot, { recursive: true, force: true }));
  const channel = { name: 'test', endpoints: { openai: 'https://example.org/v1' }, models: ['one', 'two'],
    modelSlots: { default: 'two' } };
  const resolve = (backendId, options) => resolveAcpChannelEnv({ dataRoot, backendId, channel, key: 'fixture', ...options });
  const kimi = resolve('acp:kimi');
  assert.equal(kimi.KIMI_MODEL_NAME, 'two');
  assert.equal(kimi.KIMI_MODEL_BASE_URL, channel.endpoints.openai);
  assert.equal(kimi.KIMI_MODEL_PROVIDER_TYPE, 'openai');
  const home = resolve('acp:zcode').ZCODE_HOME;
  const file = join(home, 'v2/provider_config.json');
  const config = () => JSON.parse(readFileSync(file)).config;
  assert.equal(config().defaultModelSelection.modelId, 'two');
  if (process.platform !== 'win32') assert.equal(statSync(file).mode & 0o777, 0o600);
  channel.transport = 'gateway';
  const gatewayEndpoint = { v1Url: 'http://127.0.0.1:9010/v1', token: 'local' };
  assert.deepEqual(resolve('acp:kimi'), {});
  assert.deepEqual(resolve('acp:zcode'), {});
  assert.equal(resolve('acp:kimi', { gatewayEndpoint }).KIMI_MODEL_API_KEY, 'local');
  resolve('acp:zcode', { gatewayEndpoint });
  const provider = config().providerConfigRules.providerRules[0].config;
  assert.equal(provider.api.baseUrl, gatewayEndpoint.v1Url);
  assert.equal(provider.access.apiKey, 'local');
  const session = join(home, 'session');
  writeFileSync(session, '');
  syncAcpChannelFiles(dataRoot, 'acp:zcode', null);
  assert.equal(existsSync(file), false);
  assert.ok(existsSync(session));
});
