import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { DshBackend } from '../bridge/pua-bridge/lib/mobile/dsh-backend.js';
import { localEngine } from '../bridge/pua-bridge/lib/mobile/child.js';

test('a standalone adapter supplies its own features and can decline mid-turn delivery', async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'host-peer-'));
  const id = 'sample';
  const placements = [];
  const session = {
    ref: { backendId: id, sessionId: 's' }, cwd: dataRoot, status: 'idle',
    capabilities: { steer: false },
    history: async () => [], subscribe: () => () => {},
    async submit(input, placement) { placements.push(placement); return { accepted: true }; },
    async dispose() {},
  };
  const adapter = {
    id, descriptor: { label: 'Sample' }, detect: async () => ({ installed: true }),
    policy: {
      apiKeyForm: 'key', modeCommand: 'policy', defaultModes: ['audit'], previewBeforeWake: true,
      instructionFile: 'SAMPLE.md', usage: async () => [{ label: 'Month', remaining: 7 }],
    },
    open: async () => session,
  };
  const hub = new AgentHub({ dataRoot, adapters: [adapter], load: async () => ({}) });
  t.after(async () => { await hub.dispose(); await rm(dataRoot, { recursive: true, force: true }); });
  const [row] = await hub.list();
  assert.equal(row.id, id);
  assert.equal(row.features.supportsApiKey, true);
  assert.equal(row.features.supportsPreviewBeforeWake, true);
  assert.deepEqual(row.features.defaultModes, ['audit']);
  const key = await hub.start({ backendId: id, target: { kind: 'create', cwd: dataRoot } });
  const caps = await hub.capabilities(key);
  assert.equal(caps.instructionFile, 'SAMPLE.md');
  assert.equal(caps.modeCommand, 'policy');
  assert.equal(caps.steer, false);
  assert.equal(caps.steerImages, false);
  assert.equal((await hub.backendUsage(id)).allowances[0].remaining, 7);
  await hub.submit(key, { text: 'next', clientMessageId: 'one' }, 'steer');
  assert.deepEqual(placements, ['followup']);
});

test('the embedded adapter serves the same session catalog and preview without starting a second process', async () => {
  const ctx = new EventEmitter();
  ctx.get = name => {
    assert.equal(name, 'sessionController');
    return {
      list: async () => ({ items: [{ sessionId: 'one', cwd: '/repo' }, { sessionId: 'two', origin: 'subagent' }] }),
      events: async ({ address }) => {
        assert.equal(address.sessionId, 'one');
        return { records: [], hasMore: true };
      },
    };
  };
  const adapter = new DshBackend(localEngine(ctx));
  assert.deepEqual((await adapter.catalog.list({})).map(r => r.id), ['one']);
  assert.deepEqual(await adapter.catalog.preview('one', { limit: 5 }), { events: [], hasEarlier: true });
  await adapter.dispose();
});

test('desktop and embedded hosts use identical adapter policies and lifecycle semantics', async () => {
  for (const name of ['harness-policy', 'harness-registry', 'hub', 'commands', 'channel-adapters', 'channels', 'acp-env']) {
    const source = base => readFile(new URL('../' + base + '/lib/agents/' + name + '.js', import.meta.url), 'utf8');
    assert.equal(await source('agent-host'), await source('bridge/pua-bridge'), name);
  }
});
