import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const desktop = fileURLToPath(new URL('../agent-host', import.meta.url));
const embedded = fileURLToPath(new URL('../bridge/pua-bridge', import.meta.url));
function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'pua-plugins-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  return root;
}
function install(root, id, harness, entry, folder = id) {
  const path = join(root, 'plugins', folder);
  mkdirSync(path, { recursive: true });
  writeFileSync(join(path, 'plugin.json'), JSON.stringify({ apiVersion: 1, id, name: 'Test ' + id, harness }));
  if (entry) writeFileSync(join(path, 'adapter.mjs'), entry);
  return path;
}

test('embedded and desktop Host package the same harnesses and manifest loader', () => {
  const source = base => join(base, 'lib/agents');
  const files = base => readdirSync(join(source(base), 'harnesses'), { recursive: true, withFileTypes: true })
    .filter(entry => entry.isFile()).map(entry => join(entry.parentPath.slice(source(base).length + 1), entry.name)).sort();
  assert.deepEqual(files(desktop), files(embedded));
  const assets = readFileSync(join(desktop, 'pubspec.yaml'), 'utf8').split('\n').map(line => line.trim());
  for (const name of [...files(desktop), 'plugin-manifests.js', 'harness-plugins.js', 'oauth-files.js']) {
    const directory = name.slice(0, name.lastIndexOf('/') + 1);
    assert.ok(assets.includes('- lib/agents/' + directory), `Missing Flutter asset directory for ${name}`);
    assert.deepEqual(readFileSync(join(source(desktop), name)), readFileSync(join(source(embedded), name)), name);
  }
});

test('each bundled harness owns its catalog, channels, installation and MCP entries', t => {
  const root = fixture(t);
  cpSync(join(desktop, 'lib'), join(root, 'lib'), { recursive: true });
  cpSync(join(desktop, 'package.json'), join(root, 'package.json'));
  const query = (known = []) => JSON.parse(execFileSync(process.execPath, ['--input-type=module', '-e', `
    import { AgentHub } from './lib/agents/hub.js';
    import { CHANNEL_TARGETS } from './lib/agents/channel-adapters.js';
    import { installationOf } from './lib/agents/agent-install.js';
    import { locations } from './lib/managed/mcp-sources.js';
    const hub = new AgentHub({dataRoot: process.cwd(), peers: []});
    const ids = (await hub.list({fast:true})).map(b => b.id);
    const install = process.argv.slice(1).filter(id => installationOf(id, {}));
    const mcp = [...locations(process.cwd(),[])].map(s => s.agent);
    console.log(JSON.stringify({ids, channels:CHANNEL_TARGETS, install, mcp}));
    await hub.dispose();
  `, ...known], { cwd: root, env: { ...process.env, HOME: root } }));
  const dir = join(root, 'lib/agents/harnesses');
  const known = readdirSync(dir).map(folder => {
    const { id, harness } = JSON.parse(readFileSync(join(dir, folder, 'plugin.json')));
    return id;
  });
  const installed = query(known);
  assert.deepEqual(new Set(installed.ids), new Set(known));
  for (const id of known) {
    const name = id;
    renameSync(join(dir, name), join(root, 'away'));
    const remaining = query(known);
    for (const [key, list] of Object.entries(installed)) {
      assert.deepEqual(remaining[key], list.filter(item => item !== id && item !== name), id + ' ' + key);
    }
    renameSync(join(root, 'away'), join(dir, name));
  }
  assert.deepEqual(query(known), installed);
  renameSync(dir, join(root, 'away'));
  assert.deepEqual(query(known), { ids: [], channels: [], install: [], mcp: [] });
});

for (const base of [desktop, embedded]) {
  const { AgentHub } = await import(join(base, 'lib/agents/hub.js'));
  const label = base === desktop ? 'desktop' : 'embedded';
  test(label + ' only shares in-flight catalogs for the requested adapter and scope', async t => {
    const root = fixture(t);
    install(root, 'books', { entry: 'adapter.mjs' }, `
      let count = 0;
      export const policy = {
        nativePlugins: { prefix: [], verbs: { list: ['--version'] }, catalog: {
          all: async read => {
            const version = ++count;
            await read(['-p', 'true']);
            return { rows: [{ value: 'all-' + version }] };
          },
          local: async () => ({ rows: [{ value: 'local' }] }),
        } },
      };
      export function create({ id, name }) {
        return { id, descriptor: { label: name },
          detect: async () => ({ installed:true, executablePath:process.execPath }),
          open() {} };
      }`);
    const hub = new AgentHub({ dataRoot: root, load: async () => ({}) });
    t.after(() => hub.dispose());
    const id = 'plugin:books';
    const [row] = await hub.list();
    assert.deepEqual(row.features.nativePlugins[0].catalog, ['all', 'local']);
    const list = async scope => (await hub.nativePlugin(id, 'list', undefined, scope)).rows[0].value;
    await assert.rejects(list('constructor'), { code:'unsupported' });
    assert.deepEqual(await Promise.all(['all', 'local', 'all'].map(list)), ['all-1', 'local', 'all-1']);
    assert.equal(await list('all'), 'all-2');
  });

  test(label + ' discovers an ACP distribution and isolates incompatible, duplicate and broken entries', async t => {
    const root = fixture(t);
    const acp = { command: 'fixture-command-not-installed', args: ['acp'] };
    const dir = install(root, 'clinic', { acp, defaultModes: ['audit'], loginHint: 'clinic login',
      install: { kind: 'npm-global', packages: [{ name: '@fixture/clinic', version: '1.2.3' }] } });
    install(root, 'dupe', { acp });
    install(root, 'dupe', { acp }, null, 'second');
    install(root, 'bad', { entry: 'adapter.mjs' }, "throw Error('private data')");
    install(root, 'unsafe', { entry: '../bad/adapter.mjs' });
    install(root, 'invalid', { acp: { command: 'x', args: [1] } });
    install(root, 'bad-manager', { acp, entry: 'adapter.mjs' },
      "export const policy = { nativePlugins: { prefix: [], verbs: { list: 21 } } };");
    const other = install(root, 'future', { acp });
    writeFileSync(join(other, 'plugin.json'), '{"id":"future","name":"Future","apiVersion":2}');
    const warnings = [];
    const hub = new AgentHub({ dataRoot: root, logger: { warn: msg => warnings.push(msg) } });
    const id = 'plugin:clinic';
    try {
      const rows = await hub.list({ only: [id, 'plugin:bad-manager'] });
      assert.deepEqual(rows.filter(b => b.id.startsWith('plugin:')).map(b => b.id), [id]);
      const row = rows.find(b => b.id === id);
      assert.equal(row.install.version, 'latest');
      assert.equal(row.verifiedVersion, '1.2.3');
      assert.equal(row.features.loginHint, 'clinic login');
      assert.deepEqual(row.features.defaultModes, ['audit']);
      assert.ok(row.features.installable && row.features.channelBinding && row.versioned);
      assert.ok((await hub.channels()).targets.some(t => t.backend === id));
      assert.ok(warnings.length >= 5);
      assert.doesNotMatch(warnings.join(' '), /private data/);
    } finally { await hub.dispose(); }
    rmSync(dir, { recursive: true });
    const next = new AgentHub({ dataRoot: root });
    try { assert.ok(!(await next.list({ fast: true })).some(b => b.id === id)); }
    finally { await next.dispose(); }
  });

  test(label + ' loads a standalone adapter with login, commands, usage and session lifecycle', async t => {
    const root = fixture(t);
    install(root, 'lab', { entry: 'adapter.mjs' }, `
      let signed = false;
      export function auth({id, action}) {
        if (action === 'login') signed = true;
        if (action === 'logout') signed = false;
        return { backend: id, state: 'completed', auth: signed ? 'ok' : 'missing' };
      }
      export const policy = {
        nativePlugins: { prefix: [], verbs: { list: ['--version'] } },
        logout: 'account', defaultModes: ['review'], usage: async () => [{label:'Day',remaining:2}],
        commands: () => [{ name:'report', aliases:['r'], execute: async args => 'report ' + args }],
      };
      export function create({ id, name }) {
        return { id, descriptor: { label: name }, detect: async () => ({ installed: true, executablePath: process.execPath }),
          async open({ cwd }) {
            return { ref: { backendId:id, sessionId:'first' }, cwd, status:'idle',
              capabilities:{ models:{ current:()=>({model:'lab-1'}), list:async()=>[{id:'lab-1'}] } },
              history:async()=>[], subscribe:()=>()=>{}, dispose:async()=>{} };
          }
        };
      }`);
    const hub = new AgentHub({ dataRoot: root, load: async () => ({}) });
    t.after(() => hub.dispose());
    const id = 'plugin:lab';
    const [row] = await hub.list();
    assert.equal(row.features.channelBinding, false);
    assert.deepEqual(row.features.nativePlugins, [{ id: 'list', needsTarget: false }]);
    assert.equal((await hub.nativePlugin(id, 'list')).output, process.version);
    await assert.rejects(hub.nativePlugin(id, 'install', 'some-plugin'), {code: 'unsupported'});
    assert.equal((await hub.authBackend(id, 'status')).auth, 'missing');
    assert.equal((await hub.authBackend(id, 'login')).auth, 'ok');
    assert.equal(row.id, id);
    assert.ok(row.features.hostLogin && row.features.supportsUsage);
    const key = await hub.start({ backendId: id, target: { kind: 'create', cwd: root } });
    const caps = await hub.capabilities(key);
    assert.equal(caps.models.current, 'lab-1');
    assert.ok(caps.commands.some(c => c.aliasOf === 'report'));
    assert.equal((await hub.backendUsage(id)).allowances[0].remaining, 2);
    assert.equal((await hub.submit(key, { text: '/r sample', clientMessageId: 'one' })).accepted, true);
    await new Promise(resolve => setImmediate(resolve));
    const snapshot = hub.attach(key, () => {});
    assert.ok(snapshot.events.some(e => e.type === 'command.result' && e.text === 'report sample'));
    snapshot.detach();
    await hub.close(key);
    assert.equal((await hub.authBackend(id, 'logout')).auth, 'missing');
  });
}

test('the example Host plugin emits source a separately installed client pack can render', async t => {
  const root = fixture(t);
  const examples = fileURLToPath(new URL('../../examples/pua-plugins/', import.meta.url));
  cpSync(join(examples, 'local-count'), join(root, 'plugins/local-count'), { recursive: true });
  const { AgentHub } = await import('../agent-host/lib/agents/hub.js');
  const hub = new AgentHub({ dataRoot: root });
  t.after(() => hub.dispose());
  const key = await hub.start({ backendId: 'plugin:local-count', target: { kind: 'create', cwd: root } });
  await hub.submit(key, { text: '你好', clientMessageId: 'first' });
  const snapshot = hub.attach(key, () => {});
  const report = snapshot.events.find(e => e.type === 'assistant.message').blocks[0].text;
  snapshot.detach();
  assert.match(report, /metrics\nBytes=6\nCode points=2/);
  const { pluginManifests } = await import('../agent-host/lib/agents/plugin-manifests.js');
  const pack = pluginManifests(examples, assert.fail).find(p => p.manifest.id === 'metrics').manifest;
  assert.equal(pack.markdown.fences.metrics, 'render:measurements');
  assert.equal(pack.markdown.renderers.measurements.target, 'table');
});
