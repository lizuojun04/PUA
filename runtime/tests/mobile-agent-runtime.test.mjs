import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { once } from 'node:events';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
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
  const host = await createMobileHost({ dir, engine, token });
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
    assert.equal((await fetch(url + '/runtime', { headers: { ...headers, origin: 'https://example.org' } })).status, 401);
    const initial = await post({ action: 'init', dsh: false });
    assert.equal(initial.dsh, null);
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
    const first = await post({ action: 'start' });
    assert.equal((await next).generation, first.generation);
    assert.ok((await catalog()).some(row => row.name === 'old'));
    assert.equal((await post({ action: 'stop' })).dsh, null);
    assert.ok((await catalog()).some(row => row.name === 'old'));
    const second = await post({ action: 'start' });
    assert.ok(first.dsh.token !== second.dsh.token);
    const text = '会话记录'.repeat(120000);
    const activity = await post({ action: 'activity' });
    assert.deepEqual(activity, { count: 0, busy: false });
    const stopped = post({ action: 'wait', generation: second.generation });
    await post({ action: 'focus', agent: 'codex' });
    assert.equal((await stopped).dsh, null);
    assert.ok((await catalog()).some(row => row.name === 'old'));
    const file = await post({ action: 'handoff', text });
    assert.equal((await stat(file.path)).mode & 0o777, 0o400);
    assert.ok(await readFile(file.path, 'utf8') === text);
    ws.close();
  } finally { await host.close(); }
});

test('MCP is opt-in for DSH, CLI and delegation, revocable across process lifetimes', async t => {
  const { engine, dir } = await setup(t);
  const make = () => mobileCatalog({ dir, engine, web: {} });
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
    assert.equal((await engine.driver.agents())[0].id, 'dsh');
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
  const access = await mobileCatalog({ dir, engine, web: {} });
  const received = {};
  const backend = id => ({
    id, descriptor: { id, label: id },
    async open(target, host) {
      received[id] = host;
      return { ref: { backendId:id, sessionId:target.sessionId }, cwd:dir, status:'idle', capabilities:{},
        history:async()=>[], subscribe:()=>()=>{}, async dispose(){} };
    },
  });
  const hub = new AgentHub({ dataRoot:dir, mcpAccess:access, peers:[engine.driver],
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
