import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import test from 'node:test';
import { PeerServer } from '../bridge/pua-bridge/lib/agents/peer-server.js';
import { connectMcp } from '../bridge/pua-bridge/lib/agents/mcp-access.js';
import { mobileCatalog } from '../bridge/pua-bridge/lib/mobile/catalog.js';
import { importServers } from '../bridge/pua-bridge/lib/mobile/import-servers.js';
import { mcpManager } from '../bridge/pua-bridge/lib/mobile/mcp-manager.js';

const anchor = process.env.DSH_PREFIX && join(process.env.DSH_PREFIX, 'package.json');
const end = () => new AbortController().signal;
const install = { kind: 'http', name: 'notes', url: 'https://example.invalid/mcp' };
const call = async (loan, name, input) => {
  const res = await loan.request('pua_mcp', 'tools/call', { name, arguments: input }, end());
  return JSON.parse(res.content[0].text);
};

async function setup(t) {
  const dir = await mkdtemp(join(tmpdir(), 'mobile-mcp-'));
  const catalogs = [];
  const open = async () => {
    const access = await mobileCatalog({ dir, anchor, web: {} });
    access.manager = mcpManager(access);
    catalogs.push(access);
    return access;
  };
  t.after(async () => {
    for (const access of catalogs) { await access.shutdown(); await access.close(); }
    await rm(dir, { recursive: true, force: true });
  });
  return { dir, access: await open(), open };
}

test('session identity, private ownership, collision, sharing, and durable revoke', async t => {
  const { access, open } = await setup(t);
  const codex = await access.lend('codex', end()), other = await access.lend('acp:kimi', end());
  assert.equal((await call(codex, 'mcp_install', { ...install, name: 'pua_mcp' })).code, 'mcp-conflict');
  assert.equal((await call(codex, 'mcp_tools', { name: 'pua_mcp' })).code, 'mcp-denied');
  assert.equal((await call(codex, 'mcp_install', { ...install, actor: 'dsh' })).code, 'mcp-invalid');
  const attempts = await Promise.all([install, { ...install, name: 'alias' }].map(i => call(codex, 'mcp_install', i)));
  assert.equal(attempts[0].status, 'saved');
  assert.equal(attempts[1].code, 'mcp-duplicate');
  assert.equal(await codex.permits('notes'), true);
  assert.deepEqual(await call(other, 'mcp_list'), []);
  assert.equal((await call(other, 'mcp_install', install)).code, 'mcp-conflict');
  assert.equal((await call(other, 'mcp_uninstall', { name: 'notes' })).code, 'mcp-denied');
  assert.equal((await call(other, 'mcp_tools', { name: 'notes' })).code, 'mcp-denied');
  const save = async agents => {
    const row = (await access.list()).servers.find(r => r.name === 'notes');
    await access.save({ ...row, agents, shared: false });
  };
  await save(['codex','acp:kimi']);
  assert.equal(await other.permits('notes'), false);
  assert.equal(await (await access.lend('acp:kimi', end())).permits('notes'), true);
  assert.equal((await call(codex, 'mcp_uninstall', { name: 'notes' })).code, 'mcp-denied');
  await save([]);
  assert.equal(await codex.permits('notes'), false);
  assert.equal((await call(codex, 'mcp_uninstall', { name: 'notes' })).code, 'mcp-denied');
  assert.equal(await (await (await open()).lend('codex', end())).permits('notes'), false);
});

test('all adapters use session-scoped MCP loans, including native DSH', { skip: !anchor }, async t => {
  const { dir, access } = await setup(t);
  const server = new PeerServer(dir);
  try {
    for (const id of ['codex','claude','acp:agy','acp:kimi','acp:zcode','acp:opencode','acp:gemini',
      'acp:qwen','acp:pi','acp:dsh','acp:custom-example']) {
      const loan = await server.lend(access, id);
      assert.deepEqual(loan.servers.map(s => s.name), ['pua_mcp']);
      assert.ok(!loan.servers[0].trusted);
      loan.end();
    }
    const loan = await server.lend(access, 'dsh');
    const names = async () => (await access.lend('dsh', end())).servers;
    const client = await connectMcp(anchor, { ...loan.servers[0], transport: 'stdio' });
    try {
      assert.equal(client.getServerVersion().name, 'pua_mcp');
      assert.match(client.getInstructions(), /mcp_list/);
      assert.deepEqual((await client.listTools()).tools.map(t => t.name).sort(), [
        'mcp_call', 'mcp_configure', 'mcp_install', 'mcp_list', 'mcp_search', 'mcp_tools', 'mcp_uninstall', 'mcp_update',
      ]);
      const run = async (name, args) => {
        const result = await client.callTool({ name, arguments: args });
        assert.ok(!result.isError);
      };
      await run('mcp_install', install);
      assert.deepEqual(await names(), ['notes','pua_mcp']);
      await run('mcp_uninstall', { name: 'notes' });
      assert.deepEqual(await names(), ['pua_mcp']);
    } finally { await client.close(); }
  } finally { await server.close(); }
});

test('private CLI discovery keeps secrets local, preserves unsupported rows and unrelated settings', { skip: !anchor }, async t => {
  const { dir, access } = await setup(t);
  const cwd = join(dir,'project');
  await mkdir(join(cwd,'.codex'), { recursive: true });
  const file = join(cwd,'.codex/config.toml');
  const raw = '# keep\nmodel = "demo"\n[mcp_servers.one]\ncommand = "demo"\n[mcp_servers.one.env]\nVALUE = "private-value"\n[mcp_servers.two]\ncommand = "example"\nenabled = false\n';
  await writeFile(file, raw);
  const previous = process.env.HOME;
  process.env.HOME = dir;
  t.after(() => { process.env.HOME = previous; });
  const options = { dir, anchor, access, workspaces: [cwd] };
  const { found } = await importServers(options);
  const one = found.find(r => r.name === 'one');
  assert.equal(one.status, 'ready');
  assert.equal(JSON.stringify(found).includes('private-value'), false);
  assert.equal(found.find(r => r.name === 'two').status, 'unsupported');
  await importServers(options, one.id);
  assert.equal(await readFile(file, 'utf8'), '# keep\nmodel = "demo"\n[mcp_servers.two]\ncommand = "example"\nenabled = false\n');
  const folder = join(dir,'mcp-backups');
  assert.equal(await readFile(join(folder,(await readdir(folder))[0]),'utf8'), raw);
  const row = (await access.list()).servers.find(r => r.name === 'one');
  assert.deepEqual(row.agents, ['codex']);
  assert.ok(!JSON.stringify(row).includes('private-value'));
  const codex = await access.lend('codex', end());
  assert.equal((await call(codex, 'mcp_uninstall', { name: 'one' })).code, 'mcp-denied');
});

test('identical CLI entries migrate to one instance only after the updated preview is confirmed', async t => {
  const { dir, access } = await setup(t);
  const previous = process.env.HOME;
  process.env.HOME = dir;
  t.after(() => { process.env.HOME = previous; });
  const options = { dir, anchor, access, workspaces: [] };
  for (const [folder, file] of [['.kimi','mcp.json'],['.gemini','settings.json']]) {
    await mkdir(join(dir,folder));
    await writeFile(join(dir,folder,file), JSON.stringify({ mcpServers: { demo: { command: 'demo' } } }));
  }
  const { found } = await importServers(options);
  const first = found.find(r => r.agent === 'acp:kimi'), other = found.find(r => r.agent === 'acp:gemini');
  await importServers(options, first.id);
  await assert.rejects(importServers(options, other.id), /mcp-conflict/);
  const second = (await importServers(options)).found.find(r => r.agent === 'acp:gemini');
  assert.equal(second.merge, 'demo');
  await importServers(options, second.id);
  assert.deepEqual((await access.list()).servers.filter(s => s.source === 'mobile').map(s => s.agents), [['acp:kimi','acp:gemini']]);
  assert.deepEqual((await importServers(options)).found.filter(s => s.name === 'demo'), []);
});
