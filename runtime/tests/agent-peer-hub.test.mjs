import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function fakeModule() {
  const set = []; let next = 0;
  const backend = (id, label) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set(), sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      return {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: {
          native: {},
          models: { list: async () => [], current: () => ({ model: 'm0' }), set: async ({ model }) => { if (model === 'gone') throw new Error('no such model'); set.push([id, 'model', model]); return { kind: 'switched' }; } },
          modes: { list: () => [], current: () => 'default', set: async mode => { set.push([id, 'mode', mode]); } },
          effort: { levels: () => [], current: () => null, set: async effort => { set.push([id, 'effort', effort]); } },
        },
        history: async () => [], subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
    },
  });
  return { set, module: { claudeBackend: backend('claude', 'Claude Code'), codexBackend: backend('codex', 'Codex'), ACP_PRESETS: [], createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label), useClaudeSdkModule() {}, closeAllCodexHubs() {} } };
}

const hubs = t => {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-peer-hub-'));
  const all = []; t.after(async () => { for (const hub of all) await hub.dispose().catch(() => {}); rmSync(dataRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); });
  return (fake, options) => { const hub = new AgentHub({ dataRoot, load: async () => fake.module, ...options }); all.push(hub); return hub; };
};

test('DSH takes part by its own command, unless the host is DSH', async t => {
  const hub = hubs(t), ids = async options => (await hub(fakeModule(), options).list()).map(({ id }) => id);
  assert.deepEqual(await ids({ peers: [] }), ['claude', 'codex', 'acp:dsh']);
  const driver = { owns: key => key.startsWith('dsh/'), agents: async () => [], sessions: () => [] };
  assert.deepEqual(await ids({ peers: [driver] }), ['claude', 'codex']);
  assert.deepEqual(await ids({}), ['claude', 'codex'], 'nobody to take part with');
});
