import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { connectMcp } from '../bridge/pua-bridge/lib/agents/mcp-access.js';
import { PeerServer } from '../bridge/pua-bridge/lib/agents/peer-server.js';
import { setTimeout as sleep } from 'node:timers/promises';
import { officialConnectors } from '../bridge/pua-bridge/lib/mobile/official.js';
import { mobileCatalog } from '../bridge/pua-bridge/lib/mobile/catalog.js';
import { mobileConnectors } from '../bridge/pua-bridge/lib/mobile/connectors.js';
import { mkdir, writeFile } from 'node:fs/promises';

const signal = () => new AbortController().signal;

test('Linux connector packages and the bundled Android engine use the same DSH release for shared patches', async () => {
  const read = name => readFile(new URL(name, import.meta.url), 'utf8');
  const { dependencies } = JSON.parse(await read('../../tooling/desktop/linux/mcp/package.json'));
  const { harness } = JSON.parse(await read('../agent-host/lib/agents/harnesses/dsh/plugin.json'));
  const version = harness.install.packages.find(pkg => pkg.name === '@deepseek-ai/dsh').version;
  assert.ok((await read('../build-runtime.sh')).includes('DSH_VERSION:-' + version + '}'));
  for (const name of ['@deepseek-ai/dsh-cli-account', '@deepseek-ai/dsh-mcp-client']) {
    assert.equal(dependencies[name], version, name);
  }
});

function fixture(registry) {
  const accounts = new Map(), cli = new Map(), mcp = new Map(), executed = [];
  registry[Symbol.for('pua.official.cli')] = cli;
  registry[Symbol.for('pua.official.mcp')] = mcp;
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

async function standalone(dir) {
  const registry = {}, state = fixture(registry);
  const api = officialConnectors(state.ctx, registry);
  const rows = await api.list();
  const connectors = {
    rows: () => rows, active: 0,
    async request(...args) {
      this.active++;
      try { return await api.request(...args); }
      finally { this.active--; }
    },
  };
  const engine = { endpoint: null, catalog: () => null, start() { assert.fail('DSH launched'); } };
  const access = await mobileCatalog({ dir, engine, web: {}, connectors });
  return { access, connectors };
}

test('app-owned connectors require grants for every agent, cancel on revoke and keep credentials out of the cache', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'connector-'));
  const { access, connectors } = await standalone(dir);
  t.after(async () => {
    await access.close();
    await access.shutdown();
    await rm(dir, { recursive: true, force: true });
  });
  const name = 'official_notion';
  const row = async () => (await access.list()).servers.find(r => r.name === name);
  const grant = async agents => access.save({ ...await row(), agents, shared: false });
  assert.deepEqual((await row()).agents, []);
  assert.equal((await access.lend('codex', signal())).servers.includes(name), false);
  await grant(['codex']);
  assert.equal((await access.lend('agy', signal())).servers.includes(name), false);
  assert.equal((await access.lend('dsh', signal())).servers.includes(name), false);
  assert.doesNotMatch(await readFile(join(dir, 'mcp-access.json'), 'utf8'), /private-grant|fixture-user|example.org/);
  await grant(['codex','dsh']);
  const native = await access.lend('dsh', signal());
  assert.deepEqual(native.servers, [name]);
  assert.equal((await native.request(name, 'tools/list', {}, signal())).tools[0].name, 'search');
  const session = await access.lend('codex', signal());
  assert.deepEqual(session.servers, [name]);
  const tools = await session.request(name, 'tools/list', {}, signal());
  assert.equal(tools.tools[0].name, 'search');
  const active = session.request(name, 'tools/call', { name: 'wait' }, signal());
  const rejected = assert.rejects(active);
  const started = AbortSignal.timeout(3000);
  while (!connectors.active) await sleep(1, undefined, { signal: started });
  await grant([]);
  await rejected;
  assert.equal(await native.permits(name), false);
  assert.equal(connectors.active, 0);
  await assert.rejects(session.request(name, 'tools/list', {}, signal()), /revoked/);
});

const anchor = resolve(process.env.DSH_PREFIX ?? 'runtime/.work/arm64-v8a/dsh-prefix', 'package.json');
test('the packaged SDK calls both connector types through a scoped stdio loan', { skip: !existsSync(anchor) }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'connector-stdio-'));
  const { access, connectors } = await standalone(dir);
  const server = new PeerServer(dir);
  t.after(async () => {
    await server.close();
    await access.close();
    await access.shutdown();
    await rm(dir, { recursive: true, force: true });
  });
  const grant = async (name, agents) => {
    const row = (await access.list()).servers.find(r => r.name === name);
    await access.save({ ...row, agents, shared: false });
  };
  await grant('official_notion', ['codex', 'agy']);
  await grant('official_feishu', ['codex']);
  const other = await server.lend(access, 'agy');
  assert.deepEqual(other.servers.map(s => s.name), ['official_notion']);
  other.end();
  const loan = await server.lend(access, 'codex');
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

test('the app loads, disables, resumes and removes an account without a DSH host', { skip: !existsSync(anchor) }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'connector-app-'));
  async function install(_, root, id) {
    await mkdir(join(root, id, 'lib'), { recursive: true });
    await writeFile(join(root, id, 'lib/index.js'), `
export const name = 'test-notion';
export const inject = ['connectorAccounts'];
export function apply(ctx) {
  const links = ctx.get('mobileLinks')[Symbol.for('pua.official.mcp')];
  const wire = { run: fn => fn(new AbortController().signal), client: {
    listTools: async () => ({ tools: [{ name: 'search' }] }),
    callTool: async () => ({ content: [{ type: 'text', text: 'ok' }] }),
  } };
  links.set('notion', { wire, url: 'https://example.org', grant: 'private-grant' });
  ctx.effect(() => () => links.delete('notion'));
  ctx.effect(() => ctx.connectorAccounts.register({
    key: 'mcp:notion', packageName: '@deepseek-ai/dsh-notion', copy: {}, operations: [],
    present: () => ({ phase: 'connected' }), source: {
      snapshot: () => ({}), refresh() {}, observe: () => () => {},
    },
  }));
}`);
  }
  const open = () => mobileConnectors({ dir, anchor, install, origin: () => 'http://127.0.0.1' });
  let service = await open();
  t.after(async () => { await service.close(); await rm(dir, { recursive: true, force: true }); });
  const run = op => service.manage({ op, id: 'notion' });
  assert.deepEqual((await run('list')).installed, []);
  assert.equal((await run('install')).installed[0].account.display.phase, 'connected');
  const [row] = service.rows();
  assert.equal(row.dsh, false);
  const call = () => service.request({ ...row.settings, method: 'tools/call', params: { name: 'search' } }, signal());
  assert.equal((await call()).content[0].text, 'ok');
  await service.close();
  service = await open();
  assert.equal((await call()).content[0].text, 'ok');
  assert.doesNotMatch(await readFile(join(dir, 'connectors/installed.json'), 'utf8'), /private-grant|example.org/);
  await run('disable');
  assert.deepEqual(service.rows(), []);
  await assert.rejects(call());
  await run('enable');
  assert.equal((await call()).content[0].text, 'ok');
  await run('uninstall');
  await assert.rejects(call());
  await run('install');
  assert.notEqual(row.revision, service.rows()[0].revision);
  await assert.rejects(call());
});

test('web profile activation moves once and preserves other bundles, disabled packages and overrides', async t => {
  const home = await mkdtemp(join(tmpdir(), 'connector-profile-'));
  const dir = join(home, 'pua/agents');
  const profile = join(home, 'profiles/web');
  const plugin = '@deepseek-ai/dsh-linear';
  const source = join(profile, 'node_modules', plugin);
  const manifest = join(profile, 'package.json');
  await mkdir(source, { recursive: true });
  await writeFile(join(source, 'package.json'), JSON.stringify({ version: '0.3.0-rc.2' }));
  const other = { dependencies: { [plugin]: '0.3.0-rc.2', '@deepseek-ai/dsh-notion': '0.3.0-rc.2' }, private: true };
  await writeFile(manifest, JSON.stringify({ ...other, dsh: { profile: { bundles: [plugin, 'other'] } } }));
  const service = await mobileConnectors({ dir, anchor });
  t.after(async () => { await service.close(); await rm(home, { recursive: true, force: true }); });
  assert.deepEqual(JSON.parse(await readFile(manifest)), { ...other, dsh: { profile: { bundles: ['other'] } } });
  assert.deepEqual(service.rows(), []);
  await service.manage({ op: 'uninstall', id: 'linear' });
  assert.ok(existsSync(join(source,'package.json')));
  const reopened = await mobileConnectors({ dir, anchor });
  assert.deepEqual((await reopened.manage({ op: 'list' })).installed, []);
  await reopened.close();
});
