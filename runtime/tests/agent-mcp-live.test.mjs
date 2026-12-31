import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands, runAgentCommand } from '../agent-host/lib/agents/commands.js';
import { connectMcp } from '../agent-host/lib/agents/mcp-access.js';
import { mobileCatalog } from '../agent-host/lib/managed/catalog.js';
import { mcpManager } from '../agent-host/lib/managed/mcp-manager.js';

async function waitFor(check) {
  for (let i = 0; i < 200; i++) { if (check()) return; await sleep(10); }
  assert.fail('timed out waiting for ' + check);
}

const anchor = process.env.DSH_PREFIX && join(process.env.DSH_PREFIX, 'package.json');

test('live MCP approvals stay on the caller and reload restores the same session', { skip: !anchor, timeout: 15000 }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'agent-live-mcp-'));
  const access = await mobileCatalog({ dir, anchor, web: {} });
  access.manager = mcpManager(access);
  const launches = [], updates = [], restored = {};
  const api = {
    mcpServerStatus: async () => [],
    async setMcpServers(configs) {
      updates.push(configs);
      return { errors: {}, added: Object.keys(configs), removed: [] };
    },
  };
  const backend = id => ({
    id, descriptor: { label: id }, detect: async () => ({ installed: true }),
    async open(target, host) {
      launches.push({ id, target, servers: host.mcpServers });
      return {
        ref: { backendId: id, sessionId: target.sessionId }, cwd: dir, status: 'idle',
        capabilities: id === 'claude' ? { native: { query: () => api } } : {
          models: { current: () => ({ model: 'selected' }), set: ({ model }) => { restored.model = model; } },
          effort: { current: () => 'high', set: effort => { restored.effort = effort; } },
        },
        history: async () => [], subscribe: () => () => {}, async dispose() {},
      };
    },
  });
  const hub = new AgentHub({ dataRoot: dir, mcpAccess: access, peers: [], load: async () => ({
    claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [],
  }) });
  const ops = createAgentCommands(hub);
  const send = async (op, params) => {
    const reply = await runAgentCommand(ops, { op, ...params });
    assert.equal(reply.ok, true, JSON.stringify(reply.error));
    return reply.result;
  };
  t.after(async () => {
    await hub.dispose();
    await access.shutdown();
    await rm(dir, { recursive: true, force: true });
  });
  for (const backendId of ['codex', 'claude']) {
    await hub.start({ backendId, target: { kind: 'resume', sessionId: 'chat', cwd: dir } });
  }
  const client = await connectMcp(anchor, { ...launches[0].servers.find(s => s.name === 'pua_mcp'), transport: 'stdio' });
  const key = 'codex/chat';
  const call = async (name, args) => JSON.parse((await client.callTool({ name, arguments: args })).content[0].text);
  const ask = async () => {
    await waitFor(() => hub.pendingAsks(key).length > 0);
    const [item] = hub.pendingAsks(key);
    assert.deepEqual(hub.pendingAsks('claude/chat'), []);
    assert.match(item.text, /codex.*notes.*claude/);
    assert.doesNotMatch(item.text, /example\.invalid/);
    assert.equal(item.options[0].kind, 'reject');
    return item.id;
  };
  try {
    const schema = (await client.listTools()).tools.find(s => s.name === 'mcp_grant').inputSchema;
    assert.ok(schema.properties.agents.items.enum.includes('claude'));
    assert.equal((await send('mcp-access')).agentPolicy, 'ask');
    const name = 'notes', target = { name, agents: ['claude'] };
    assert.equal((await call('mcp_install', { name, kind: 'http', url: 'https://example.invalid' })).status, 'saved');
    const denied = call('mcp_grant', target);
    await hub.answerAsk(key, await ask(), { option: 'reject' });
    assert.equal((await denied).code, 'mcp-rejected');
    const grant = call('mcp_grant', target);
    const id = await ask();
    assert.throws(() => hub.respondPermission(key, id, { kind: 'allow-always' }), { code: 'bad-request' });
    await send('permission', { key, requestId: id, decision: { kind: 'allow-once', optionId: 'grant' } });
    assert.equal((await grant).status, 'granted');
    await waitFor(() => updates.length === 1);
    assert.equal(updates[0].notes.type, 'stdio');
    assert.equal(updates[0].notes.args.at(-1), '--lazy');
    const pending = call('mcp_revoke', target);
    const cancelled = await ask();
    await send('mcp-policy-set', { mode: 'off' });
    assert.equal((await pending).code, 'mcp-cancelled');
    assert.deepEqual(hub.pendingAsks(key), []);
    assert.deepEqual(await hub.answerAsk(key, cancelled, { option: 'revoke' }), { already: true });
    assert.equal((await call('mcp_revoke', target)).code, 'mcp-policy-off');
    await send('mcp-policy-set', { mode: 'allow' });
    assert.equal((await call('mcp_revoke', target)).status, 'revoked');
    await waitFor(() => updates.length === 2);
    assert.deepEqual(updates[1], {});
    const overview = await send('mcp-access');
    assert.deepEqual(overview.reloads.map(s => s.key), [key]);
    const { instanceId } = overview.reloads[0];
    await assert.rejects(hub.reloadMcp(key, 'stale'), { code: 'not-live' });
    await send('mcp-reload', { key, instanceId });
    assert.deepEqual(restored, { model: 'selected', effort: 'high' });
    assert.equal(launches.length, 3);
    assert.equal(launches[2].target.kind, 'resume');
    assert.equal(launches[2].target.sessionId, 'chat');
    assert.deepEqual(launches[2].servers.map(s => s.name), ['notes', 'pua_mcp']);
    assert.deepEqual((await send('mcp-access')).reloads, []);
  } finally { await client.close(); }
});
