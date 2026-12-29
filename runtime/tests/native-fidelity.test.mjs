import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { pluginManager } from '../agent-host/lib/agents/native-plugins.js';

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), 'pua-fidelity-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test('native plugin verbs are adapter-owned and arguments stay literal', async t => {
  const dir = fixture(t);
  const path = join(dir, 'agent');
  writeFileSync(path, '#!/usr/bin/env node\nconsole.log(JSON.stringify(process.argv.slice(2)))', { mode: 0o755 });
  const manager = pluginManager({ prefix: ['extension'], verbs: { list: ['ls'], install: ['add', '{target}'], market: ['marketplace', 'list'] } },
    path, { ...process.env, HOME: dir });
  assert.deepEqual(manager.actions, [
    { id: 'list', needsTarget: false }, { id: 'install', needsTarget: true }, { id: 'market', needsTarget: false },
  ]);
  assert.deepEqual(JSON.parse((await manager.execute('market')).output), ['extension', 'marketplace', 'list']);
  assert.deepEqual(JSON.parse((await manager.execute('list')).output), ['extension', 'ls']);
  const id = 'path with spaces/*';
  assert.deepEqual(JSON.parse((await manager.execute('install', id)).output), ['extension', 'add', id]);
  for (const [adapter, verb] of [['codex', 'upgrade'], ['claude', 'update']]) {
    const { policy } = await import('../agent-host/lib/agents/harnesses/' + adapter + '/adapter.js');
    const manager = pluginManager(policy.nativePlugins, path, { ...process.env, HOME: dir });
    const { output } = await manager.execute('marketplace-update', 'team');
    assert.deepEqual(JSON.parse(output), ['plugin', 'marketplace', verb, 'team']);
  }
  await assert.rejects(manager.execute('install'), { code: 'bad-request' });
  await assert.rejects(manager.execute('uninstall', id), { code: 'unsupported' });
  await assert.rejects(manager.execute('install', '--help'), { code: 'bad-request' });
});

test('Codex plugin catalogs keep native IDs, recognize partial results and query local markets separately', async t => {
  const dir = fixture(t);
  const path = join(dir, 'codex');
  const { policy } = await import('../agent-host/lib/agents/harnesses/codex/adapter.js');
  const opaque = 'app-' + 'a'.repeat(32);
  writeFileSync(path, `#!/usr/bin/env node
    const args = process.argv.slice(2).join(' ');
    const entry = {pluginId:'mail@work',name:'mail',installed:true,enabled:true,
      marketplaceName:'work',version:'1.0',source:{id:'app-mail'}};
    if (args === 'plugin marketplace list --json') {
      console.log(JSON.stringify({marketplaces:[{name:'work'}]}));
    } else if (args === 'plugin list --json --available --marketplace work') {
      console.error('failed to clean up stale arg0 dirs');
      console.log(JSON.stringify({installed:[entry],available:[]}));
    } else if (args === 'plugin list --json --available') {
      console.error('Warning: failed to list remote marketplace plugins');
      console.log(JSON.stringify({installed:[{...entry,enabled:false}],
        available:[{name:'${opaque}',pluginId:'${opaque}@work',marketplaceName:'work'}]}));
    } else process.exit(1);
  `, { mode: 0o755 });
  const manager = pluginManager(policy.nativePlugins, path, { ...process.env, HOME: dir });
  assert.deepEqual(manager.actions.find(a => a.id === 'list').catalog, ['all', 'local']);
  const full = await manager.catalog('all');
  assert.match(full.warning, /partial/);
  assert.deepEqual(full.rows.map(r => r.status), ['disabled', 'available']);
  assert.equal(full.rows[1].label, 'app-aaaaaaaa…aaaa');
  assert.equal(full.rows[1].value, opaque + '@work');
  const local = await manager.catalog('local');
  assert.equal(local.warning, undefined);
  assert.deepEqual(local.rows, [{ label:'mail', value:'mail@work', status:'enabled',
    marketplace:'work', version:'1.0', source:'app-mail' }]);
  writeFileSync(path, '#!/bin/sh\necho not-json');
  await assert.rejects(manager.catalog('all'), { code: 'plugin-failed', message: /Invalid plugin catalog/ });
});

test('native plugin lists preserve large multiline catalogs and report output overflow separately', async t => {
  const dir = fixture(t);
  const path = join(dir, 'catalog');
  writeFileSync(path, `#!/usr/bin/env node
    process.stdout.write(process.argv[2] === 'large' ? 'x'.repeat(17 * 1024 * 1024)
      : 'plugin entry\\n'.repeat(100000) + 'last entry\\n');
  `, { mode: 0o755 });
  const manager = pluginManager({ prefix: [], verbs: { list: ['list'], large: ['large'] } }, path, { ...process.env, HOME: dir });
  const { output } = await manager.execute('list');
  assert.equal(output.split('\n').length, 100001);
  assert.ok(output.endsWith('\nlast entry'));
  await assert.rejects(manager.execute('large'), { code: 'plugin-failed', message: /output exceeds 16 MiB/ });
});

test('a plugin manager can supply pnpm without overriding the user PATH or changing other commands', async t => {
  const dir = fixture(t);
  const bundled = join(dir, 'tools');
  mkdirSync(bundled);
  const cli = join(dir, 'agent');
  writeFileSync(cli, '#!/bin/sh\nexec pnpm "$@"', { mode: 0o755 });
  writeFileSync(join(bundled, 'pnpm'), '#!/bin/sh\necho bundled "$@"', { mode: 0o755 });
  const env = { HOME: dir, PATH: dir };
  const { policy } = await import('../agent-host/lib/agents/harnesses/dsh/adapter.js');
  const manager = pluginManager({ ...policy.nativePlugins, extraBin: bundled }, cli, env);
  assert.equal((await manager.execute('list')).output, 'bundled plugin --profile acp list');
  assert.equal(env.PATH, dir);
  writeFileSync(join(dir, 'pnpm'), '#!/bin/sh\necho user "$@"', { mode: 0o755 });
  assert.equal((await manager.execute('list')).output, 'user plugin --profile acp list');
});

test('bundled ACP sends only negotiated attachments, directories and native session operations', { timeout: 15000 }, async t => {
  const dir = fixture(t);
  const agent = join(dir, 'agent.cjs');
  writeFileSync(agent, `
    let pending;
    require('node:readline').createInterface({ input: process.stdin }).on('line', line => {
      const { id, method, params, result: response } = JSON.parse(line);
      if (id === 'permission') {
        return console.log(JSON.stringify(response.outcome?.optionId === 'deny-later'
          ? { jsonrpc: '2.0', id: pending, result: { stopReason: 'end_turn' } }
          : { jsonrpc: '2.0', id: pending, error: { code: -32602, message: 'wrong approval id' } }));
      }
      if (!method?.startsWith('session/') && method !== 'initialize') return;
      const { sessionId, title, prompt, additionalDirectories } = params;
      require('node:fs').appendFileSync(__dirname + '/log', JSON.stringify({ method, sessionId, title, prompt, additionalDirectories }) + '\\n');
      if (method === 'session/prompt') {
        pending = id;
        return console.log(JSON.stringify({ jsonrpc: '2.0', id: 'permission', method: 'session/request_permission',
          params: { sessionId, toolCall: { toolCallId: 'a1', title: 'Inspect' },
            options: [{ optionId: 'deny', kind: 'reject_once', name: 'Decline' },
              { optionId: 'deny-later', kind: 'reject_always', name: 'Decline always' }] } }));
      }
      const result = {
        initialize: { protocolVersion: 1, agentCapabilities: { loadSession: true,
          promptCapabilities: { embeddedContext: true, audio: true },
          sessionCapabilities: { fork: {}, close: {}, title: {}, archive: {}, delete: {}, additionalDirectories: {} } } },
        'session/new': { sessionId: 'one' }, 'session/fork': { sessionId: 'two' },
      }[method] ?? {};
      console.log(JSON.stringify({ jsonrpc: '2.0', id, result }));
    });
  `);
  const real = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const stub = id => ({ id, descriptor: { label: id } });
  const hub = new AgentHub({ dataRoot: dir, load: async () => ({ ...real,
    claudeBackend: stub('claude'), codexBackend: stub('codex'),
    ACP_PRESETS: [{ key: 'probe', label: 'Probe', command: process.execPath, args: [agent] }],
  }) });
  t.after(() => hub.dispose());
  const backendId = 'acp:probe';
  const key = await hub.start({ backendId, target: { kind: 'create', cwd: dir, additionalDirectories: [tmpdir()] } });
  const caps = await hub.capabilities(key);
  assert.deepEqual(caps.actions, ['rename', 'fork', 'archived', 'delete']);
  assert.equal(caps.fork, false);
  assert.equal(caps.images, null);
  assert.equal(caps.audio && caps.embeddedContext && caps.additionalDirectories, true);
  assert.equal(caps.modes, null);
  let ask, finish;
  const pending = new Promise(resolve => { ask = resolve; });
  const done = new Promise(resolve => { finish = resolve; });
  hub.attach(key, msg => {
    for (const event of msg.events ?? []) {
      if (event.type === 'permission.request') ask(event.request.requestId);
      if (event.type === 'turn.end') finish(event);
    }
  });
  const input = { text: 'hello', clientMessageId: 'u1', attachments: [
    { kind: 'audio', base64: 'AQI=', mediaType: 'audio/wav', name: 'x.wav' },
    { kind: 'file', base64: 'AwQ=', mediaType: 'text/plain', name: 'a b.txt' },
  ] };
  assert.equal((await hub.submit(key, input)).accepted, true);
  const requestId = await pending;
  assert.throws(() => hub.respondPermission(key, requestId, {kind:'allow-once', optionId:'deny'}), {code:'bad-request'});
  hub.respondPermission(key, requestId, {kind:'reject', optionId:'deny-later'});
  assert.notEqual((await done).reason, 'error');
  const organize = op => hub.organize(backendId, 'one', op);
  await assert.rejects(organize({ action: 'fork', value: 'clone', through: 'reply' }), { code: 'unsupported' });
  assert.equal((await organize({ action: 'fork', value: 'clone' })).id, 'two');
  await organize({ action: 'rename', value: 'new name' });
  await organize({ action: 'archived', value: true });
  await organize({ action: 'archived', value: false });
  await organize({ action: 'delete' });
  const calls = readFileSync(join(dir, 'log'), 'utf8').trim().split('\n').map(line => JSON.parse(line));
  assert.deepEqual(calls.find(c => c.method === 'session/new').additionalDirectories, [tmpdir()]);
  assert.deepEqual(calls.filter(c => c.method === 'session/prompt').map(c => c.prompt), [[
    { type: 'text', text: 'hello' }, { type: 'audio', data: 'AQI=', mimeType: 'audio/wav' },
    { type: 'resource', resource: { uri: 'attachment:///a%20b.txt', mimeType: 'text/plain', blob: 'AwQ=' } },
  ]]);
  assert.deepEqual(calls.filter(c => c.method === 'session/set_title').map(c => [c.sessionId,c.title]),
    [['two', 'clone'], ['one', 'new name']]);
  for (const op of ['fork','archive','unarchive','delete']) {
    assert.deepEqual(calls.filter(c => c.method === 'session/' + op).map(c => c.sessionId), ['one']);
  }
});
