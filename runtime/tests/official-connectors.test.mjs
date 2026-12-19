// The account owner is the pinned plugin process, not the receiving backend.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { connectMcp } from '../bridge/dsh-go-bridge/lib/agents/mcp-access.js';
import { PeerServer } from '../bridge/dsh-go-bridge/lib/agents/peer-server.js';
import { setTimeout as sleep } from 'node:timers/promises';
import { officialConnectors } from '../bridge/dsh-go-bridge/lib/mobile/official.js';
import { mobileCatalog } from '../bridge/dsh-go-bridge/lib/mobile/catalog.js';
import { DshEngine } from '../bridge/dsh-go-bridge/lib/mobile/dsh.js';

const signal = () => new AbortController().signal;

function fixture(registry) {
  const accounts = new Map(), cli = new Map(), mcp = new Map(), executed = [];
  registry[Symbol.for('dsh-go.official.cli')] = cli;
  registry[Symbol.for('dsh-go.official.mcp')] = mcp;
  const ctx = { get: k => k === 'connectorAccounts' ? { accounts } : undefined, on() {}, effect() {} };
  const state = { phase: 'connected', id: 'fixture-user', accounts, mcp, cli, ctx, executed };
  const statuses = {
    feishu: () => JSON.stringify({ appId: 'app', identities: { user: { verified: true, available: true, openId: state.id } } }),
    dingtalk: () => JSON.stringify({ authenticated: true, corp_id: 'corp', user_id: state.id }),
    wecom: () => 'Status: authorized\nBot ID: ' + state.id,
    'tencent-meeting': () => 'Logged in\nUserName: ' + state.id,
  };
  for (const id of ['notion', 'linear', 'tencent-docs', ...Object.keys(statuses)]) {
    const packageName = '@deepseek-ai/dsh-' + id;
    accounts.set(statuses[id] ? packageName : 'mcp:' + id, {
      packageName, entry: () => ({ display: { phase: state.phase } }),
    });
    if (statuses[id]) {
      const account = { state: 'connected' };
      cli.set(packageName, { snapshot: () => ({ account }), options: { executor: {
        async run(args) {
          if (args[0] === 'auth') return { exitCode: 0, stdout: statuses[id]() };
          executed.push(args);
          return { exitCode: 0, stdout: id, stderr: 'not-for-agents' };
        },
      } } });
    } else {
      mcp.set(id, { grant: 'private-grant', url: 'https://example.org', wire: {
        run: fn => fn(new AbortController().signal),
        client: {
          listTools: async () => ({ tools: [{ name: 'search', inputSchema: { type: 'object' } }] }),
          async callTool(params, { signal }) {
            if (params.name === 'wait') await new Promise(resolve => signal.addEventListener('abort', resolve));
            signal.throwIfAborted();
            return { content: [{ type: 'text', text: params.arguments.q }] };
          },
        },
      } });
    }
  }
  return state;
}

test('official accounts use their live OAuth clients or the fixed vendor command, never account operations', async () => {
  const registry = {}, state = fixture(registry);
  const api = officialConnectors(state.ctx, registry);
  const rows = await api.list();
  assert.equal(rows.length, 7);
  assert.doesNotMatch(JSON.stringify(rows), /private-grant|fixture-user|example.org/);
  const commands = { feishu: 'im', dingtalk: 'im', wecom: 'message', 'tencent-meeting': 'meeting' };
  for (const { settings } of rows) {
    const run = (method, params = {}) => api.request({ ...settings, method, params }, signal());
    const [tool] = (await run('tools/list')).tools;
    if (commands[settings.id]) {
      const command = args => run('tools/call', { name: 'run', arguments: { args } });
      const group = commands[settings.id];
      assert.equal(tool.name, 'run');
      assert.equal((await command([group,'--help'])).content[0].text, settings.id);
      for (const args of [['auth','show'], ['sh','-c','exit'], [group,'--profile=other'],
        [group,'--data','@local'], [group,'--token','other'], [group,'--host=other']]) {
        await assert.rejects(command(args));
      }
      state.id = 'different-account';
      await assert.rejects(command([group,'--help']));
      state.id = 'fixture-user';
    } else {
      assert.equal(tool.name, 'search');
      const search = () => run('tools/call', { name: 'search', arguments: { q: 'test' } });
      assert.equal((await search()).content[0].text, 'test');
      state.mcp.get(settings.id).grant = 'reconnected';
      await assert.rejects(search());
    }
  }
  assert.equal(state.executed.length, 4);
  state.phase = 'disconnected';
  assert.deepEqual(await api.list(), []);
  state.phase = 'connected';
  state.accounts.clear();
  assert.deepEqual(await api.list(), []);
});

const childSource = `
import { mountMobileChild } from '${new URL('../bridge/dsh-go-bridge/lib/mobile/child.js', import.meta.url)}';
const state = (${fixture.toString()})(process);
mountMobileChild(state.ctx);
console.log('http://127.0.0.1:' + process.argv.at(-1) + '/?token=' + crypto.randomUUID());`;

test('real mobile IPC requires a grant, wakes the service, cancels on revoke and keeps credentials out of the cache', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'connector-'));
  const engine = new DshEngine(['--input-type=module','-e', childSource, '--','--port','0']);
  const access = await mobileCatalog({ dir, engine, web: {} });
  t.after(async () => {
    await access.close();
    await access.shutdown();
    await engine.stop();
    await rm(dir, { recursive: true, force: true });
  });
  await engine.start();
  const name = 'official_notion';
  const row = async () => (await access.list()).servers.find(r => r.name === name);
  const grant = async agents => access.save({ ...await row(), agents, shared: false });
  assert.deepEqual((await row()).agents, []);
  assert.equal((await access.lend('codex', signal())).servers.includes(name), false);
  await grant(['codex']);
  assert.equal((await access.lend('acp:agy', signal())).servers.includes(name), false);
  assert.equal((await access.lend('dsh', signal())).servers.includes(name), false);
  assert.doesNotMatch(await readFile(join(dir, 'dsh-mcp.json'), 'utf8'), /private-grant|fixture-user|example.org/);
  await engine.stop();
  const session = await access.lend('codex', signal());
  assert.deepEqual(session.servers, [name]);
  assert.equal(engine.endpoint, null);
  const tools = await session.request(name, 'tools/list', {}, signal());
  assert.equal(tools.tools[0].name, 'search');
  assert.ok(engine.endpoint);
  const active = session.request(name, 'tools/call', { name: 'wait' }, signal());
  const rejected = assert.rejects(active);
  const started = AbortSignal.timeout(3000);
  while (!engine.activeConnectors) await sleep(1, undefined, { signal: started });
  await grant([]);
  await rejected;
  assert.equal(engine.activeConnectors, 0);
  await assert.rejects(session.request(name, 'tools/list', {}, signal()), /revoked/);
});

const anchor = resolve(process.env.DSH_PREFIX ?? 'runtime/.work/arm64-v8a/dsh-prefix', 'package.json');
test('the packaged SDK calls both connector types through a scoped stdio loan', { skip: !existsSync(anchor) }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'connector-stdio-'));
  const engine = new DshEngine(['--input-type=module', '-e', childSource, '--', '--port', '0']);
  const access = await mobileCatalog({ dir, engine, web: {} });
  const server = new PeerServer({}, dir);
  t.after(async () => {
    await server.close();
    await access.close();
    await access.shutdown();
    await engine.stop();
    await rm(dir, { recursive: true, force: true });
  });
  await engine.start();
  const grant = async (name, agents) => {
    const row = (await access.list()).servers.find(r => r.name === name);
    await access.save({ ...row, agents, shared: false });
  };
  await grant('official_notion', ['codex', 'acp:agy']);
  await grant('official_feishu', ['codex']);
  const other = await server.lend(access, 'acp:agy');
  assert.deepEqual(other.servers.map(s => s.name), ['official_notion']);
  other.end();
  const loan = await server.lend(access, 'codex');
  loan.bind('codex/test');
  assert.equal(loan.servers.length, 2);
  for (const spec of loan.servers) {
    assert.doesNotMatch(JSON.stringify(spec), /private-grant|fixture-user|example.org/);
    const client = await connectMcp(anchor, { ...spec, transport: 'stdio' });
    try {
      const [tool] = (await client.listTools()).tools;
      const search = spec.name === 'official_notion';
      const args = search ? { q: 'notes' } : { args: ['im', '--help'] };
      const call = () => client.callTool({ name: tool.name, arguments: args });
      assert.equal((await call()).content[0].text, search ? 'notes' : 'feishu');
      await grant(spec.name, []);
      await assert.rejects(call());
    } finally { await client.close(); }
  }
  loan.end();
});
