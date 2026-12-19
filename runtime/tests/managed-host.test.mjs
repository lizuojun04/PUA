import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { cp, mkdtemp, mkdir, readFile, readdir, rm, symlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { startAgentHost } from '../agent-host/lib/server.js';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { bundledPackage } from '../bridge/dsh-go-bridge/lib/mobile/bundled-package.js';
import { DshBackend } from '../bridge/dsh-go-bridge/lib/mobile/dsh-backend.js';

test('desktop ships the same application tools as mobile', async () => {
  const folder = new URL('../agent-host/lib/managed/', import.meta.url);
  for (const file of await readdir(folder)) {
    const source = new URL('../bridge/dsh-go-bridge/lib/mobile/' + file, import.meta.url);
    assert.deepEqual(await readFile(new URL(file, folder)), await readFile(source), file);
  }
});

test('desktop authorizes shared MCP without a DSH endpoint and restores grants', async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'managed-host-'));
  t.after(() => rm(dataRoot, { recursive: true, force: true }));
  const agents = ['codex', 'acp:dsh'];
  for (const restart of [false, true]) {
    const host = await startAgentHost({ dataRoot, toolsAnchor: join(dataRoot, 'package.json') });
    const url = new URL(host.url);
    const headers = { authorization: 'Bearer ' + url.searchParams.get('token') };
    const post = body => fetch(url.origin + '/runtime', { method: 'POST', headers, body: JSON.stringify(body) });
    let ws;
    try {
      assert.equal((await fetch(url.origin + '/runtime')).status, 401);
      assert.equal((await fetch(url.origin + '/dsh-go/v1/dsh', { headers })).status, 404);
      const ping = await fetch(url.origin + '/dsh-go/v1/agent-host?ping=1', { headers });
      assert.equal((await ping.json()).applicationTools, true);
      assert.deepEqual(await (await post({ action: 'connectors', op: 'list' })).json(), { installed: [] });
      ws = new WebSocket(url.origin.replace('http:', 'ws:') + '/dsh-go/v1/agent-backends/channel', { headers });
      await once(ws, 'open');
      async function send(op, params = {}) {
        ws.send(JSON.stringify({ id: op, op, ...params }));
        for (;;) {
          const message = JSON.parse((await once(ws, 'message'))[0].data);
          if (message.id !== op) continue;
          assert.equal(message.ok, true, JSON.stringify(message.error));
          return message.result;
        }
      }
      const notes = async () => (await send('mcp-access')).servers.find(row => row.name === 'notes');
      if (!restart) {
        assert.equal((await post({ action: 'mcp', name: 'notes',
          settings: { transport: 'stdio', command: 'node', args: ['-v'] } })).status, 200);
        const { name, version } = await notes();
        await send('mcp-access-set', { name, version, agents, shared: false });
      }
      assert.deepEqual((await notes()).agents, agents);
    } finally {
      ws?.close();
      await host.close();
    }
  }
});

test('Android removes the packaged DSH, remembers removal and restores offline', {
  skip: !process.env.DSH_PREFIX,
}, async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'bundled-dsh-'));
  t.after(() => rm(dataRoot, { recursive: true, force: true }));
  const prefix = join(dataRoot, 'prefix');
  const modules = join(prefix, 'node_modules');
  const source = join(process.env.DSH_PREFIX, 'node_modules');
  const name = '@deepseek-ai/dsh';
  const manifest = join(modules, name, 'package.json');
  await mkdir(modules, { recursive: true });
  await cp(join(source, name), join(modules, name), { recursive: true });
  await symlink(join(source, 'tar'), join(modules, 'tar'), 'dir');
  await writeFile(join(dataRoot, 'history'), 'saved');
  let starts = 0;
  const engine = { endpoint: null, catalog: () => [], async start() { starts++; }, async stop() {} };
  const open = async () => new AgentHub({ dataRoot, peers: [],
    adapters: [new DshBackend(engine, await bundledPackage(prefix, dataRoot, name))] });
  let hub = await open();
  const status = async () => (await hub.list({ only: [] })).find(row => row.id === 'dsh');
  try {
    const before = await status();
    assert.equal(before.uninstallTarget, name);
    await hub.uninstall('dsh', name);
    await assert.rejects(readFile(manifest), { code: 'ENOENT' });
    await hub.dispose();
    hub = await open();
    await hub.focus('dsh');
    assert.equal(starts, 0);
    assert.equal((await status()).installed, false);
    assert.equal((await status()).install.kind, 'bundled');
    assert.equal((await hub.install('dsh')).ok, true);
    assert.equal((await status()).version, before.version);
    assert.equal(await readFile(join(dataRoot, 'history'), 'utf8'), 'saved');
  } finally { await hub.dispose(); }
});

test('external CLI availability survives restart and never deletes the executable', async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'external-cli-'));
  t.after(() => rm(dataRoot, { recursive: true, force: true }));
  const path = join(dataRoot, 'external');
  await writeFile(path, 'external');
  const backend = id => ({ id, descriptor: { label: id }, async detect() { return { installed: true, path }; } });
  const open = () => new AgentHub({ dataRoot, peers: [], load: async () => ({
    codexBackend: backend('codex'), claudeBackend: backend('claude'), ACP_PRESETS: [],
  }) });
  let hub = open();
  const status = async () => (await hub.list({ only: ['codex'], refresh: true })).find(row => row.id === 'codex');
  try {
    assert.equal((await status()).externalEnabled, true);
    await hub.setExternalEnabled('codex', false);
    await hub.dispose();
    hub = open();
    assert.equal((await status()).externalEnabled, false);
    await assert.rejects(hub.start({ backendId: 'codex', target: { kind: 'create', cwd: dataRoot } }), { code: 'agent-disabled' });
    await hub.setExternalEnabled('codex', true);
    assert.equal((await status()).installed, true);
    assert.equal(await readFile(path, 'utf8'), 'external');
  } finally { await hub.dispose(); }
});
