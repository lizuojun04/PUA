import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { once } from 'node:events';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { DshBackend } from '../bridge/dsh-go-bridge/lib/mobile/dsh-backend.js';
import { DshEngine } from '../bridge/dsh-go-bridge/lib/mobile/dsh.js';
import { createMobileHost } from '../bridge/dsh-go-bridge/lib/mobile/host.js';
import { mobileCatalog } from '../bridge/dsh-go-bridge/lib/mobile/catalog.js';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

const fixture = `
import { mountMobileChild } from '${new URL('../bridge/dsh-go-bridge/lib/mobile/child.js', import.meta.url)}';
const registered = new Set();
const manager = {
  config: { servers: { get: () => ({ old: { transport: 'stdio', command: 'node' } }) } },
  register(name, settings) {
    if (!settings.args || registered.has(name)) throw new Error('duplicate');
    registered.add(name);
    return () => registered.delete(name);
  }
};
const ctx = { get: k => k === 'mcpManager' ? manager : undefined, on() {}, effect() {} };
mountMobileChild(ctx);
console.log('http://127.0.0.1:' + process.argv.at(-1) + '/?token=' + crypto.randomUUID());
`;
async function setup(t) {
  const engine = new DshEngine(['--input-type=module', '-e', fixture, '--', '--port', '0']);
  const dir = await mkdtemp(join(tmpdir(), 'mobile-agents-'));
  t.after(async () => { await engine.stop(); await rm(dir, { recursive: true, force: true }); });
  return { engine, dir };
}

test('Android control requires owner auth, independent cold start and DSH stop/restart', async t => {
  const { engine, dir } = await setup(t);
  await writeFile(join(dir, 'session-settings.json'), JSON.stringify({ idleMinutes: 0, maxLive: 2 }));
  const token = randomUUID();
  const host = await createMobileHost({ dir, adapters: [new DshBackend(engine)], token });
  try {
    host.server.listen(0, '127.0.0.1');
    await once(host.server, 'listening');
    const url = 'http://127.0.0.1:' + host.server.address().port;
    const headers = { authorization: 'Bearer ' + token };
    const post = async args => {
      const response = await fetch(url + '/runtime', { method: 'POST', headers, body: JSON.stringify(args) });
      assert.equal(response.status, 200);
      return response.json();
    };
    assert.equal((await fetch(url + '/runtime')).status, 401);
    assert.equal((await fetch(url + '/mcp/oauth/callback/' + 'a'.repeat(64))).status, 404);
    assert.equal((await fetch(url + '/mcp/oauth/callback/other')).status, 401);
    assert.deepEqual(await post({ action: 'connectors', op: 'list' }), { installed: [] });
    assert.equal((await fetch(url + '/runtime', { headers: { ...headers, origin: 'https://example.org' } })).status, 401);
    const initial = await post({ action: 'init', agent: 'codex' });
    assert.deepEqual(initial.extensions, {});
    const path = '/dsh-go/v1/agent-backends/channel';
    const ws = new WebSocket(url.replace('http:', 'ws:') + path, { headers });
    await once(ws, 'open');
    const catalog = async () => {
      ws.send(JSON.stringify({ op: 'mcp-access', id: 'read' }));
      let event; do { [event] = await once(ws, 'message'); } while (JSON.parse(event.data).id !== 'read');
      assert.equal(JSON.parse(event.data).ok, true, JSON.stringify(JSON.parse(event.data).error));
      return JSON.parse(event.data).result.servers;
    };
    assert.deepEqual((await catalog()).map(row => row.name), ['peers']);
    const next = post({ action: 'wait', generation: 0 });
    const first = await post({ action: 'focus', agent: 'dsh' });
    assert.equal((await next).generation, first.generation);
    assert.ok((await catalog()).some(row => row.name === 'old'));
    assert.deepEqual((await post({ action: 'focus', agent: 'codex' })).extensions, {});
    assert.ok((await catalog()).some(row => row.name === 'old'));
    const second = await post({ action: 'focus', agent: 'dsh' });
    assert.ok(first.extensions.dsh.settings.token !== second.extensions.dsh.settings.token);
    const text = '会话记录'.repeat(120000);
    for (const action of ['start','stop','activity']) {
      const response = await fetch(url + '/runtime', { method: 'POST', headers, body: JSON.stringify({ action }) });
      assert.equal(response.status, 400);
    }
    const stopped = post({ action: 'wait', generation: second.generation });
    await post({ action: 'focus', agent: 'codex' });
    assert.deepEqual((await stopped).extensions, {});
    assert.ok((await catalog()).some(row => row.name === 'old'));
    const file = await post({ action: 'handoff', text });
    assert.equal((await stat(file.path)).mode & 0o777, 0o400);
    assert.ok(await readFile(file.path, 'utf8') === text);
    ws.close();
  } finally { await host.close(); }
});

test('MCP is opt-in for DSH, CLI and delegation, revocable across process lifetimes', async t => {
  const { engine, dir } = await setup(t);
  const make = () => mobileCatalog({ dir, web: {} });
  const settings = { transport: 'stdio', command: 'node' };
  let access = await make();
  const controller = new AbortController();
  const save = async (name, agents) => {
    const row = (await access.list()).servers.find(row => row.name === name);
    await access.save({ name, version: row.version, agents, shared: true });
  };
  try {
    await access.edit({ name: 'local', settings });
    await save('local', ['dsh','codex']);
    await save('peers', ['codex']);
    assert.deepEqual((await access.lend('claude', controller.signal)).servers, []);
    const loan = await access.lend('codex', controller.signal);
    assert.ok(await loan.permits('peers'));
    await engine.start();
    await access.onChange();
    assert.deepEqual((await access.lend('dsh', controller.signal)).servers,['local']);
    await save('peers', ['dsh']);
    assert.ok(!(await loan.permits('peers')));
    assert.equal(await (await access.lend('dsh', controller.signal)).permits('peers'), true);
    await engine.stop();
    await access.shutdown();
    access = await make();
    assert.deepEqual((await access.lend('codex',controller.signal)).servers,['local']);
    const row = (await access.list()).servers.find(row=>row.name==='local');
    await access.edit({ name: 'local', revision: row.revision });
    await access.edit({ name: 'local', settings });
    assert.deepEqual((await access.lend('codex',controller.signal)).servers,[]);
  } finally { controller.abort(); await access.shutdown(); }
});

test('CLI instances keep a common workspace and distinct temp directories without inherited provider keys', async t => {
  const { dir, engine } = await setup(t);
  const access = await mobileCatalog({ dir, web: {} });
  const received = {};
  const backend = id => ({
    id, descriptor: { id, label: id },
    async open(target, host) {
      received[id] = host;
      return { ref: { backendId:id, sessionId:target.sessionId }, cwd:dir, status:'idle', capabilities:{},
        history:async()=>[], subscribe:()=>()=>{}, async dispose(){} };
    },
  });
  const hub = new AgentHub({ dataRoot:dir, mcpAccess:access, peers:[], adapters:[new DshBackend(engine)],
    cliEnv: { resolve: async () => ({env:{ PATH:process.env.PATH, ANTHROPIC_API_KEY:'fixture', OPENAI_API_KEY:'fixture' }}) },
    load:async()=>({ claudeBackend:backend('claude'), codexBackend:backend('codex'), ACP_PRESETS:[] }) });
  try {
    for (const backendId of ['codex','claude']) {
      await hub.start({backendId,target:{kind:'resume',sessionId:'one',cwd:dir}});
      const host = received[backendId];
      assert.equal(host.cwd,dir);
      assert.equal(host.env.OPENAI_API_KEY,undefined);
      assert.equal(host.env.ANTHROPIC_API_KEY,undefined);
      assert.deepEqual(host.mcpServers,[]);
    }
    assert.notEqual(received.codex.env.TMPDIR,received.claude.env.TMPDIR);
  } finally { await hub.dispose(); await access.shutdown(); }
});

test('local migration rechecks the preview and grants only the original agent', {
  skip: !process.env.DSH_PREFIX,
}, async t => {
  const { dir, engine } = await setup(t);
  const previous = [process.env.CODEX_HOME, process.env.CLAUDE_CONFIG_DIR];
  process.env.CODEX_HOME = process.env.CLAUDE_CONFIG_DIR = dir;
  const anchor = join(process.env.DSH_PREFIX, 'package.json');
  const access = await mobileCatalog({ dir, web: {}, anchor });
  t.after(async () => {
    ['CODEX_HOME','CLAUDE_CONFIG_DIR'].forEach((key, i) => {
      if (previous[i] == null) delete process.env[key]; else process.env[key] = previous[i];
    });
    await access.shutdown();
  });
  const { importServers } = await import('../bridge/dsh-go-bridge/lib/mobile/import-servers.js');
  const file = join(dir,'config.toml');
  await writeFile(file, '[mcp_servers.first]\ncommand = "first"\n');
  await writeFile(join(dir,'.claude.json'), JSON.stringify({ mcpServers: { second: { command: 'second' } } }));
  const options = { dir, anchor, access, workspaces: [] };
  const { found } = await importServers(options);
  assert.equal(found.length, 2);
  await writeFile(file, '[mcp_servers.first]\ncommand = "changed"\n');
  await assert.rejects(importServers(options, found[0].id), /mcp-conflict/);
  await importServers(options, found[1].id);
  assert.deepEqual((await access.list()).servers.filter(r => r.source === 'mobile').map(r => [r.name,r.agents]), [['second',['claude']]]);
  assert.deepEqual(JSON.parse(await readFile(join(dir,'.claude.json'))).mcpServers, {});
  const next = await importServers(options);
  assert.equal(next.found[0].status, 'ready');
  await importServers(options, next.found[0].id);
  assert.equal(await readFile(file,'utf8'), '');
  assert.equal(engine.endpoint, null);
});

test('another native harness owns its session and settings while DSH is dormant', async t => {
  const { engine, dir } = await setup(t);
  const released = [];
  const adapter = {
    id: 'sample', descriptor: { label: 'Sample' }, bundled: true,
    async focus(active) { this.extension = active ? { settings: 'sample' } : undefined; },
    async open({ cwd }) {
      return {
        ref: { backendId: this.id, sessionId: 'one' }, status: 'idle', capabilities: {}, cwd,
        subscribe: () => () => {}, history: async () => [],
        async dispose() { released.push('session'); },
      };
    },
    async dispose() { released.push('adapter'); },
  };
  const hub = new AgentHub({ dataRoot: dir, adapters: [new DshBackend(engine), adapter], peers: [] });
  try {
    await hub.focus('sample');
    assert.deepEqual(hub.extensions(), { sample: { settings: 'sample' } });
    const key = await hub.start({ backendId: 'sample', target: { kind: 'create', cwd: dir } });
    assert.equal(key, 'sample/one');
    assert.equal(await hub.workspaceRoot(key), dir);
    await hub.focus('codex');
    assert.deepEqual(hub.extensions(), {});
    assert.equal(engine.endpoint, null);
    assert.deepEqual(released, []);
  } finally {
    await hub.dispose();
  }
  assert.deepEqual(released, ['session','adapter']);
});
