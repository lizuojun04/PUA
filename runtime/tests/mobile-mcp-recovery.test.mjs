import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import test from 'node:test';
import { mobileCatalog } from '../bridge/pua-bridge/lib/mobile/catalog.js';
import { mcpManager } from '../bridge/pua-bridge/lib/mobile/mcp-manager.js';
import { connectMcp } from '../bridge/pua-bridge/lib/agents/mcp-access.js';
import { PeerServer } from '../bridge/pua-bridge/lib/agents/peer-server.js';

const anchor = process.env.DSH_PREFIX && join(process.env.DSH_PREFIX, 'package.json');
const name = 'xiaohongshu-mcp', actor = 'agy';
const signal = () => new AbortController().signal;
const call = async (session, op, args = { name }) => {
  const response = await session.request('pua_mcp', 'tools/call', { name: op, arguments: args }, signal());
  return JSON.parse(response.content[0].text);
};
const fixture = `
const http = require('node:http'), fs = require('node:fs');
fs.appendFileSync('starts', '1');
http.createServer(async (req, res) => {
  if (req.method !== 'POST') return res.writeHead(405).end();
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const { method, id, params } = JSON.parse(Buffer.concat(chunks));
  if (id === undefined) return res.writeHead(202).end();
  if (params?.name === 'lost') { fs.appendFileSync('calls','1'); return req.socket.destroy(); }
  if (params?.name === 'exit') process.exit(0);
  const result = method === 'initialize'
    ? { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'fixture', version: '1' } }
    : method === 'tools/list' ? { tools: [{ name: 'probe', inputSchema: { type: 'object' } }] }
    : { content: [{ type: 'text', text: JSON.stringify({ env: process.env.TEST_FLAG }) }] };
  res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({jsonrpc:'2.0', id, result}));
}).listen(Number(process.env.PORT), '127.0.0.1');
`;

async function setup(t) {
  const dir = await mkdtemp(join(tmpdir(), 'local-mcp-'));
  const server = createServer();
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  await new Promise(resolve => server.close(resolve));
  const open = async () => {
    const access = await mobileCatalog({ dir, anchor, web: {} });
    access.manager = mcpManager(access);
    t.after(async () => { await access.shutdown(); await access.close(); });
    return access;
  };
  const access = await open();
  const session = await access.lend(actor, signal());
  const url = 'http://127.0.0.1:' + port + '/mcp';
  const result = await call(session, 'mcp_install', { name, kind: 'http', url });
  assert.equal(result.status, 'saved');
  const row = async () => (await access.list()).servers.find(s => s.name === name);
  const { revision } = await row();
  const launch = { command: process.execPath, cwd: dir, args: ['-e', fixture], env: { PORT: String(port), TEST_FLAG: 'ok' } };
  return { dir, access, open, row, launch, address: { name, revision }, session };
}

test('installed HTTP tools: separate edit rights, current ACL, session snapshot and relay instructions', { skip: !anchor }, async t => {
  const { access, row, launch, address, dir, session } = await setup(t);
  try {
    const offline = await call(session, 'mcp_tools');
    assert.equal(offline.code, 'mcp-offline');
    assert.match(offline.next, /Do not reinstall.*Local service/);
    const earlier = await access.lend('codex', signal());
    await access.save({ ...await row(), agents: [actor, 'codex'], shared: false });
    const granted = (await call(earlier, 'mcp_list', {}))[0];
    assert.equal(granted.access, 'granted');
    assert.equal(granted.attached, false);
    assert.equal((await call(earlier, 'mcp_tools')).code, 'mcp-offline');
    assert.equal((await call(await access.lend('claude', signal()), 'mcp_tools')).code, 'mcp-denied');
    const saved = await access.service({ ...address, launch });
    assert.deepEqual(saved, { enabled: true, status: 'online', count: 1 });
    const second = await access.lend(actor, signal());
    assert.deepEqual(await call(earlier, 'mcp_call', { name, tool: 'probe' }), { env: 'ok' });
    assert.ok(second.servers.includes(name));
    assert.equal((await call(second, 'mcp_list', {}))[0].manageable, false);
    assert.equal((await call(second, 'mcp_tools')).tools[0].name, 'probe');
    assert.deepEqual(await call(second, 'mcp_call', { name, tool: 'probe' }), { env: 'ok' });
    const codex = await access.lend('codex', signal());
    assert.equal((await call(codex, 'mcp_tools')).tools[0].name, 'probe');
    assert.equal((await call(codex, 'mcp_uninstall')).code, 'mcp-denied');
    const relay = new PeerServer(dir);
    try {
      const loan = await relay.lend(access, actor);
      const client = await connectMcp(anchor, { ...loan.servers.find(s => s.name === 'pua_mcp'), transport: 'stdio' });
      try {
        assert.match(client.getInstructions(), /mcp_list/);
        const reply = await client.callTool({ name: 'mcp_tools', arguments: { name } });
        assert.equal(JSON.parse(reply.content[0].text).tools[0].name, 'probe');
      } finally { await client.close(); loan.end(); }
    } finally { await relay.close(); }
    await access.save({ ...await row(), agents: [], shared: false });
    assert.equal((await call(earlier, 'mcp_call', { name, tool: 'probe' })).code, 'mcp-denied');
    assert.equal((await call(second, 'mcp_call', { name, tool: 'probe' })).code, 'mcp-denied');
    assert.equal((await access.service(address)).online, false);
  } finally { await access.shutdown(); await rm(dir, { recursive: true, force: true }); }
});

test('owner launch survives host restart, coalesces requests, recovers crashes and never replays lost writes', { skip: !anchor }, async t => {
  const { access, open, launch, address, dir } = await setup(t);
  let next;
  try {
    assert.equal((await access.service({ ...address, launch })).status, 'online');
    await access.shutdown();
    next = await open();
    await next.restore();
    const sessions = await Promise.all([next.lend(actor, signal()), next.lend(actor, signal())]);
    const check = async () => {
      const tools = await Promise.all(sessions.map(s => call(s, 'mcp_tools')));
      for (const list of tools) assert.equal(list.tools[0].name, 'probe');
    };
    await check();
    assert.equal(await readFile(join(dir,'starts'), 'utf8'), '11');
    await call(sessions[0], 'mcp_call', { name, tool: 'lost' });
    assert.equal(await readFile(join(dir,'calls'), 'utf8'), '1');
    await check();
    await call(sessions[0], 'mcp_call', { name, tool: 'exit' });
    await sleep(100);
    await check();
    assert.equal(await readFile(join(dir,'starts'), 'utf8'), '111');
    await next.service({ ...address, launch: null });
    assert.equal((await call(sessions[0], 'mcp_tools')).code, 'mcp-offline');
  } finally { await next?.shutdown(); await rm(dir, { recursive: true, force: true }); }
});

test('only explicit, local owner profiles launch, and changed binaries need fresh confirmation', async t => {
  const { access, launch, address, dir, session } = await setup(t);
  try {
    assert.equal((await call(session, 'mcp_install', { kind:'http', name:'other', url:'http://127.0.0.1:8111/mcp', launch })).code, 'mcp-invalid');
    await assert.rejects(access.service({ ...address, revision:'stale', launch }), /mcp-conflict/);
    const remote = await access.edit({ name:'outside', settings:{ url:'http://example.invalid:18060/mcp',transport:'streamable-http' } });
    await assert.rejects(access.service({ ...remote, launch }), /mcp-conflict/);
    const command = join(dir, 'program');
    await writeFile(command, '#!/bin/sh\nexit 1\n', {mode:0o700});
    assert.equal((await access.service({ ...address, launch: { ...launch, command } })).status, 'mcp-launch-failed');
    await writeFile(command, '#!/bin/sh\nexit 2\n');
    assert.equal((await call(session,'mcp_tools')).code, 'mcp-binary-changed');
    assert.equal(JSON.stringify(await access.list()).includes(command), false);
  } finally { await access.shutdown(); await rm(dir, { recursive: true, force: true }); }
});

test('AGY session/new receives an existing direct server and the discovery fallback', { skip: !anchor }, async t => {
  const { createAcpBackend } = await import('../bridge/pua-bridge/lib/vendor/agent-backends/agent-backends.mjs');
  const { dir, access, address, launch, row } = await setup(t);
  const relay = new PeerServer(dir);
  const loan = await relay.lend(access, actor);
  const cli = `
    require('node:readline').createInterface({input:process.stdin}).on('line', line => {
      const {method,id,params} = JSON.parse(line);
      if (id === undefined) return;
      if (method === 'session/new') {
        require('node:fs').writeFileSync('names', JSON.stringify(params.mcpServers.map(s => s.name)));
      }
      const result = method === 'initialize' ? {protocolVersion:params.protocolVersion,agentCapabilities:{}} : {sessionId:'test'};
      console.log(JSON.stringify({jsonrpc:'2.0',id,result}));
    });
  `;
  const backend = createAcpBackend({ key: 'agy', label: 'AGY', command: process.execPath, args: ['-e', cli] });
  let session, direct;
  try {
    assert.equal((await row()).localHttp, true);
    assert.equal((await row()).supervised, false);
    session = await backend.open({ kind: 'create', cwd: dir }, {
      cwd: dir, dataDir: dir, mcpServers: loan.servers, locale: () => 'en', warn() {}, debug() {},
    });
    assert.deepEqual(JSON.parse(await readFile(join(dir, 'names'), 'utf8')).sort(), ['pua_mcp', name]);
    assert.equal((await access.service({ ...address, launch })).status, 'online');
    assert.equal((await row()).supervised, true);
    direct = await connectMcp(anchor, { ...loan.servers.find(s => s.name === name), transport: 'stdio' });
    assert.equal((await direct.listTools()).tools[0].name, 'probe');
    assert.deepEqual(JSON.parse((await direct.callTool({name:'probe', arguments:{}})).content[0].text), {env:'ok'});
  } finally {
    await direct?.close();
    await session?.dispose();
    loan.end();
    await relay.close();
    await access.shutdown();
    await rm(dir, { recursive:true, force:true });
  }
});
