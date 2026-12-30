import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { existsSync } from 'node:fs';
import { createServer } from 'node:http';
import { mcpEntries } from '../bridge/pua-bridge/lib/agents/dsh-mcp-source.js';
import { McpAccess, connectMcp } from '../bridge/pua-bridge/lib/agents/mcp-access.js';
import { PeerServer } from '../bridge/pua-bridge/lib/agents/peer-server.js';
import { AgentHub } from '../bridge/pua-bridge/lib/agents/hub.js';
import { createAgentCommands, runAgentCommand } from '../bridge/pua-bridge/lib/agents/commands.js';

async function setup(t) {
  const root = await mkdtemp(join(tmpdir(), 'mcp-access-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const config = { transport: 'stdio', command: process.execPath, env: { DEMO: 'private-value' }, enabled: false };
  const ctx = { get: key => key === 'mcpManager' ? { config: { servers: { get: () => ({ notes: config }) } } } :
    { configuration: () => [{ entry: { options: { name: '@deepseek-ai/dsh-mcp-manager/server', id: 'custom',
      config: { serverName: 'other', transport: 'streamable-http', url: 'https://example.org', oauth: {} } } } }] } };
  let count = 0;
  const make = (connect = async () => {
    const id = ++count;
    return { listTools: async () => id, close() {} };
  }) => new McpAccess(root, () => mcpEntries(ctx), connect);
  const grant = async (access, agents, shared = false) => {
    const [row] = (await access.list()).servers;
    await access.save({ ...row, agents, shared });
  };
  return { root, config, make, grant };
}

test('grants are explicit, versioned, private, persisted and invalidated by config changes', async t => {
  const { config, make, grant } = await setup(t);
  const access = make(), abort = new AbortController();
  const view = await access.list();
  assert.equal(view.servers[1].available, false);
  assert.deepEqual(view.servers[0].nativeAccess, { id: 'dsh', label: 'DSH', enabled: false });
  assert.equal(JSON.stringify(view).includes('private-value'), false);
  assert.deepEqual((await access.lend('codex', abort.signal)).servers, []);
  await grant(access, ['codex']);
  await assert.rejects(access.save(view.servers[0]), { code: 'mcp-conflict' });
  const again = make();
  const loan = await again.lend('codex', abort.signal);
  assert.deepEqual(loan.servers, ['notes']);
  assert.deepEqual((await again.lend('claude', abort.signal)).servers, []);
  config.command = 'other';
  await assert.rejects(loan.request('notes', 'tools/list', {}, abort.signal), { code: 'mcp-denied' });
});

test('isolation by default, shared on request and live revocation', async t => {
  const { make, grant } = await setup(t);
  const access = make(), abort = new AbortController();
  const agents = ['codex', 'agy'];
  const use = async id => (await access.lend(id, abort.signal)).request('notes', 'tools/list', {}, abort.signal);
  await grant(access, agents);
  assert.notEqual(await use(agents[0]), await use(agents[1]));
  await grant(access, agents, true);
  assert.equal(await use(agents[0]), await use(agents[1]));
  const loan = await access.lend(agents[1], abort.signal);
  await grant(access, [agents[0]]);
  await assert.rejects(loan.request('notes', 'tools/list', {}, abort.signal), { code: 'mcp-denied' });
  await access.close();
});

const anchor = resolve('runtime/.work/arm64-v8a/dsh-prefix/package.json');
test('bundled MCP SDK discovers and calls tools through an untrusted session relay', { skip: !existsSync(anchor) }, async t => {
  const { make, root, grant, config } = await setup(t);
  config.args = ['-e', `
    require('node:readline').createInterface({ input: process.stdin }).on('line', line => {
      const {method, id, params} = JSON.parse(line);
      if (id === undefined) return;
      const result = method === 'initialize' ? { protocolVersion: params.protocolVersion,
        capabilities: {tools:{},resources:{}}, serverInfo:{name:'demo', version:'1'} } :
        method === 'resources/list' && params?.cursor === 'two' ? { resources:[{uri:'doc://two',name:'Two'}] } :
        method === 'resources/list' ? { resources:[{uri:'doc://one',name:'One'}],nextCursor:'two' } :
        method === 'resources/templates/list' ? {resourceTemplates:[{name:'Docs',uriTemplate:'doc://{id}'}]} :
        method === 'resources/read' ? {contents:[{uri:params.uri,text:'read it'}]} :
        method === 'tools/list' ? {tools:[{name:'hello',inputSchema:{type:'object'}}]} :
        {content:[{type:'text',text:'world'}]};
      console.log(JSON.stringify({jsonrpc:'2.0',id,result}));
    });
  `];
  const access = make(settings => connectMcp(anchor, settings));
  const server = new PeerServer(root);
  await grant(access, ['codex']);
  const loan = await server.lend(access, 'codex');
  t.after(async () => { loan.end(); await access.close(); await server.close(); });
  const [spec] = loan.servers;
  assert.equal(spec.trusted, undefined);
  assert.equal(JSON.stringify(spec).includes('private-value'), false);
  const client = await connectMcp(anchor, { ...spec, transport: 'stdio' });
  try {
    assert.equal((await client.listTools()).tools[0].name, 'hello');
    assert.equal((await client.callTool({name:'hello', arguments:{}})).content[0].text, 'world');
    assert.deepEqual((await client.listResources()).resources.map(row => row.uri), ['doc://one','doc://two']);
    assert.equal((await client.listResourceTemplates()).resourceTemplates[0].uriTemplate, 'doc://{id}');
    assert.equal((await client.readResource({uri:'doc://one'})).contents[0].text,'read it');
    const { managedResources } = await import('../agent-host/lib/agents/mcp-resources.js');
    const [{ panel }] = managedResources(loan.mcp);
    const signal = new AbortController().signal;
    const listing = await panel.action({signal, action:'templates', values:{server:'notes'}});
    const form = await panel.action({signal, action:'open', state:listing.state, values:{item:listing.components[0].options[0]}});
    assert.equal(form.components[1].value,'doc://{id}');
    await grant(access, []);
    const denied = await panel.action({signal, action:'read', state:form.state, values:{uri:'doc://one'}});
    assert.equal(denied.components[0].text,'mcp-denied');
    await assert.rejects(client.readResource({uri:'doc://one'}));
    await assert.rejects(client.callTool({name:'hello', arguments:{}}));
  } finally { await client.close(); }
});

test('owner command grants reach only the selected backend on session open', async t => {
  const { root, make } = await setup(t);
  const received = {};
  const backend = id => ({
    id, descriptor: { label: id }, detect: async () => ({ installed: true }),
    async open(target, host) {
      received[id] = host.mcpServers.map(server => server.name);
      return {
        ref: { backendId: id, sessionId: target.sessionId }, cwd: root, status: 'idle', capabilities: {},
        history: async () => [], subscribe: () => () => {}, async dispose() {},
      };
    },
  });
  const hub = new AgentHub({ dataRoot: root, mcpAccess: make(), peers: [{ owns: key => key.startsWith('dsh/') }], load: async () => ({
    claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [],
  }) });
  try {
    const ops = createAgentCommands(hub);
    const { result } = await runAgentCommand(ops, { op: 'mcp-access' });
    const { name, version } = result.servers[0];
    assert.equal((await runAgentCommand(ops, { op: 'mcp-access-set', name, version, agents: ['codex'], shared: false })).ok, true);
    for (const backendId of ['codex', 'claude']) {
      await hub.start({ backendId, target: { kind: 'resume', sessionId: 'one', cwd: root } });
    }
    assert.deepEqual(received.codex, ['notes']);
    assert.deepEqual(received.claude, []);
  } finally { await hub.dispose(); }
});

test('Streamable HTTP keeps request headers on the host and forwards tool results', { skip: !existsSync(anchor) }, async () => {
  const upstream = createServer(async (request, response) => {
    if (request.method !== 'POST') return response.writeHead(405).end();
    if (request.headers['x-demo'] !== 'test-only') return response.writeHead(403).end();
    let body = '';
    for await (const chunk of request) body += chunk;
    const { method, id, params } = JSON.parse(body);
    if (id === undefined) return response.writeHead(202).end();
    const result = method === 'initialize' ? { protocolVersion: params.protocolVersion,
      capabilities: { tools: {} }, serverInfo: { name: 'fixture', version: '1' } } :
      method === 'tools/list' ? { tools: [{ name: 'echo', inputSchema: { type: 'object' } }] } :
      { content: [{ type: 'text', text: params.arguments.text }] };
    response.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({ jsonrpc: '2.0', id, result }));
  });
  await new Promise(resolve => upstream.listen(0, '127.0.0.1', resolve));
  let client;
  try {
    client = await connectMcp(anchor, { transport: 'streamable-http', url: 'http://127.0.0.1:' + upstream.address().port,
      headers: { 'X-Demo': 'test-only' } });
    assert.equal((await client.listTools()).tools[0].name, 'echo');
    assert.equal((await client.callTool({ name: 'echo', arguments: { text: 'note' } })).content[0].text, 'note');
  } finally {
    await client?.close();
    upstream.close();
    upstream.closeAllConnections();
  }
});

test('managed server handshake never starts the upstream and lazy calls still enforce revocation', { skip: !process.env.DSH_PREFIX }, async t => {
  const { root, make, grant } = await setup(t);
  let started = 0;
  const access = make(async () => {
    started++;
    return {
      listTools: async () => ({ tools: [{ name: 'lookup', inputSchema: { type: 'object' } }] }),
      callTool: async ({ name, arguments: input }) => ({ content: [{ type: 'text', text: name + input.value }] }),
      close() {},
    };
  });
  access.manager = () => async () => ({ tools: [] });
  const server = new PeerServer(root);
  await grant(access, ['standalone']);
  const loan = await server.lend(access, 'standalone');
  t.after(async () => { loan.end(); await access.close(); await server.close(); });
  const spec = loan.servers.find(s => s.name === 'notes');
  const client = await connectMcp(join(process.env.DSH_PREFIX, 'package.json'), { ...spec, transport: 'stdio' });
  try {
    assert.deepEqual((await client.listTools()).tools.map(t => t.name), ['list_tools', 'call_tool']);
    assert.equal(started, 0);
    const found = await client.callTool({ name: 'list_tools', arguments: {} });
    assert.equal(JSON.parse(found.content[0].text).tools[0].name, 'lookup');
    const lookup = { name: 'call_tool', arguments: { tool: 'lookup', arguments: { value: 3 } } };
    assert.equal((await client.callTool(lookup)).content[0].text, 'lookup3');
    assert.equal(started, 1);
    const later = await server.lend(access, 'standalone');
    const direct = await connectMcp(join(process.env.DSH_PREFIX, 'package.json'),
      { ...later.servers.find(s => s.name === 'notes'), transport: 'stdio' });
    try {
      assert.equal((await direct.listTools()).tools[0].name, 'lookup');
      assert.equal(started, 1);
      assert.equal((await client.listTools()).tools[0].name, 'list_tools');
      await grant(access, []);
      await assert.rejects(client.callTool(lookup), /mcp-denied/);
      await assert.rejects(direct.callTool({ name: 'lookup', arguments: { value: 3 } }), /mcp-denied/);
    } finally { await direct.close(); later.end(); }
  } finally { await client.close(); }
});

test('source restrictions apply to stored grants, new loans and revocation even without a revision change', async t => {
  const { root } = await setup(t);
  const row = { name: 'tool', source: 'adapter', revision: 'v', available: true, shareable: false, excludedAgents: [] };
  const access = new McpAccess(root, () => new Map([['tool', row]]));
  const current = async () => (await access.list()).servers[0];
  await assert.rejects(access.save({ ...await current(), agents: ['cli'], shared: true }), { code: 'mcp-invalid' });
  await access.save({ ...await current(), agents: ['cli'], shared: false });
  const lease = new AbortController();
  const loan = await access.lend('cli', lease.signal);
  assert.ok(await loan.permits('tool'));
  row.excludedAgents = ['cli'];
  assert.equal(await loan.permits('tool'), false);
  assert.deepEqual((await current()).agents, []);
  assert.deepEqual((await access.lend('cli', lease.signal)).servers, []);
  await assert.rejects(access.save({ ...await current(), agents: ['cli'] }), { code: 'mcp-invalid' });
  lease.abort();
});
