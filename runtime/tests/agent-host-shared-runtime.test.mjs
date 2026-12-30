import { spawn } from 'node:child_process';
import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { connect } from 'node:net';
import { once } from 'node:events';
import { mkdir, mkdtemp, readdir, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { daemonOptions, sharedCodex } from '../agent-host/lib/agents/codex-runtime.js';
import { inspectAgy } from '../agent-host/lib/agents/harnesses/agy/native.js';
import { openCodeListener } from '../agent-host/lib/agents/harnesses/opencode/native.js';
import { multiplex, SharedAcp } from '../agent-host/lib/agents/shared-acp.js';
import { resolveAcpChannelEnv, syncAcpChannelFiles } from '../agent-host/lib/agents/acp-env.js';
import { launchOptions } from '../agent-host/lib/agents/launch-args.js';

test('Codex keeps thread sandbox flags and never redirects a custom provider or stored credentials', async () => {
  const args = launchOptions('codex', '--sandbox danger-full-access -c sqlite_home=\'"/opt/local db"\'').launchArgs;
  assert.deepEqual(daemonOptions(args), { sandbox: 'danger-full-access', sqlite: '/opt/local db' });
  assert.equal(daemonOptions(['-c', 'model_provider="custom"']), undefined);
  let attempts = 0;
  for (const options of [
    { credentialMode: 'channel' }, { credentialMode: 'external' },
    { env: { OPENAI_API_KEY: 'test' } }, { env: { CODEX_API_KEY: 'test' } },
    { args: ['--profile', 'private'] },
  ]) {
    const result = await sharedCodex({ executable: 'codex', credentialMode: 'codex', env: {}, ...options },
      options.args, () => { attempts++; }, () => true, () => { attempts++; });
    assert.equal(result, undefined);
  }
  assert.equal(attempts, 0);
});

test('Codex daemon joins idle sessions only and releases the connection on incompatibility or failed checks',
  { skip: process.platform !== 'linux' }, async t => {
    const home = await mkdtemp(join(tmpdir(), 'pua-proxy-'));
    await writeFile(join(home, 'app-server'), 'process.stdin.resume()');
    const child = spawn(process.execPath, ['app-server'], { cwd: home, argv0: 'codex', env: {} });
    t.after(() => child.kill());
    await once(child, 'spawn');
    await mkdir(join(home, 'app-server-daemon'));
    await writeFile(join(home, 'app-server-daemon/daemon.pid'), JSON.stringify({ pid: child.pid }));
    t.after(() => rm(home, { recursive: true, force: true }));
    const dir = join(home, 'app-server-control');
    await mkdir(dir);
    await writeFile(join(dir, 'app-server-control.sock'), '');
    let held = 0;
    let status = 'idle';
    const pages = [];
    const proxy = settings => {
      assert.deepEqual(settings.args, ['app-server', 'proxy', '--sock', join(dir, 'app-server-control.sock')]);
      assert.equal(typeof settings.daemonTransport, 'function');
      return {
        retain() { ++held; return () => --held; },
        async call(method, params) {
          if (method === 'config/read') return { config: { model_provider: 'openai' } };
          if (method === 'thread/loaded/list') {
            pages.push(params.cursor);
            return params.cursor ? { data: ['retained'] } : { data: ['other'], nextCursor: 'page2' };
          }
          assert.equal(method, 'thread/read');
          assert.equal(params.threadId, 'retained');
          if (!status) throw new Error('lost daemon');
          return { thread: { status: { type: status } } };
        },
      };
    };
    const settings = { executable: 'codex', env: { CODEX_HOME: home }, credentialMode: 'codex' };
    const active = await sharedCodex(settings, ['-s', 'read-only'], proxy, () => true, () => {});
    assert.equal(active.sandbox, 'read-only');
    assert.equal(held, 1);
    active.release();
    const resume = () => sharedCodex(settings, [], proxy, () => true, () => {},
      { kind: 'resume', sessionId: 'retained' });
    (await resume()).release();
    assert.deepEqual(pages, [undefined, 'page2']);
    status = 'active';
    await assert.rejects(resume(), { code: 'agent-busy' });
    status = undefined;
    await assert.rejects(resume(), { code: 'daemon-unavailable' });
    const different = { ...settings, env: { ...settings.env, HTTPS_PROXY: 'http://127.0.0.1:7890' } };
    assert.equal(await sharedCodex(different, [], proxy, () => true, () => {}), undefined);
    assert.equal(child.exitCode, null);
    const wrong = await sharedCodex(settings, [], proxy, config => !config.model_provider, () => {});
    assert.equal(wrong, undefined);
    assert.equal(held, 0);
  });

class Connection {
  alive = true;
  calls = [];
  constructor(launch, handlers) { this.handlers = handlers; }
  async request(method, params, receive) {
    this.calls.push([method, params?.sessionId]);
    if (method === 'initialize') return { agentCapabilities: { sessionCapabilities: { close: {} } } };
    if (method === 'session/load') this.update(params.sessionId);
    const value = method === 'session/new' ? { sessionId: 'first' } : method === 'session/fork' ? { sessionId: 'child' } : {};
    receive?.(value);
    return value;
  }
  notify(method, params) { this.calls.push([method, params.sessionId]); }
  close() { this.alive = false; this.handlers.exit({ code: 0 }); }
  update(sessionId) { this.handlers.notification('session/update', { sessionId }); }
}

test('one ACP handshake, separate history, notifications, cancellation and permission owners', async () => {
  const { attach, connection: wire } = multiplex({}, Connection);
  const events = [];
  const client = name => attach({
    notification: (_, event) => events.push([name, event.sessionId]),
    request: async () => name, exit: () => events.push(name + ' closed'),
  });
  const a = client('a'), b = client('b');
  await Promise.all([a.request('initialize', {}), b.request('initialize', {})]);
  await a.request('session/new', {});
  await b.request('session/load', { sessionId: 'second' });
  wire.update('first');
  wire.update('unknown');
  assert.deepEqual(events, [['b', 'second'], ['a', 'first']]);
  const ask = sessionId => wire.handlers.request('session/request_permission', { sessionId });
  assert.equal(await ask('first'), 'a');
  assert.equal(await ask('second'), 'b');
  await assert.rejects(a.request('session/prompt', { sessionId: 'second' }), /Wrong ACP/);
  b.notify('session/cancel', { sessionId: 'first' });
  a.notify('session/cancel', { sessionId: 'first' });
  await a.close();
  assert.equal((await ask('first')).outcome.outcome, 'cancelled');
  assert.ok(b.alive);
  wire.update('second');
  assert.deepEqual(wire.calls.map(([method]) => method), [
    'initialize', 'session/new', 'session/load', 'session/cancel', 'session/close',
  ]);
  wire.close();
  assert.deepEqual(events.slice(-3), ['a closed', ['b', 'second'], 'b closed']);
  assert.equal(b.alive, false);
});

test('shared ACP restricts fork setup to its creator and releases it after close', async () => {
  const { attach } = multiplex({}, Connection);
  const a = attach({ exit() {} }), b = attach({ exit() {} });
  await a.request('initialize', {});
  await a.request('session/new', {});
  const child = await a.request('session/fork', { sessionId: 'first' });
  await assert.rejects(b.request('session/set_title', child), /Wrong ACP session/);
  await assert.rejects(a.request('session/prompt', child), /Wrong ACP session/);
  await a.request('session/set_title', { ...child, title: 'Fork' });
  await a.request('session/close', child);
  await assert.rejects(a.request('session/set_title', child), /Wrong ACP session/);
  await Promise.all([a.close(), b.close()]);
});

test('shared ACP does not close a rejected load and waits for the previous close before reopening', async () => {
  const stopping = Promise.withResolvers();
  const { attach, connection: wire, owners } = multiplex({}, class extends Connection {
    async request(method, params, receive) {
      if (method === 'session/load' && params.sessionId === 'busy') throw Error('in use');
      if (method === 'session/close') await stopping.promise;
      return super.request(method, params, receive);
    }
  });
  const client = () => attach({ notification() {}, exit() {} });
  const denied = client();
  await denied.request('initialize', {});
  await assert.rejects(denied.request('session/load', { sessionId: 'busy' }), /in use/);
  await denied.close();
  assert.equal(owners.size, 0);
  const first = client(), second = client();
  const params = { sessionId: 'retained' };
  await first.request('session/load', params);
  await assert.rejects(second.request('session/resume', params), /already in use/);
  const close = first.close();
  const reopen = second.request('session/resume', params);
  stopping.resolve();
  await Promise.all([close, reopen]);
  assert.deepEqual(wire.calls.map(([method]) => method), ['initialize', 'session/load', 'session/close', 'session/resume']);
  assert.equal(owners.size, 1);
  await second.close();
  wire.close();
});

test('Antigravity official sessions share one process across opens, isolated key launches never join it', async t => {
  const pool = new SharedAcp();
  t.after(() => pool.dispose());
  const launch = { command: 'agy', args: ['acp'], env: { GEMINI_API_KEY: '', GOOGLE_GEMINI_BASE_URL: '' } };
  const prepare = value => pool.prepare('acp:agy', value, Connection);
  const shared = await prepare(launch);
  assert.equal(typeof shared, 'function');
  assert.equal(await prepare(launch), shared);
  assert.equal(await prepare({ ...launch, env: { GEMINI_API_KEY: 'test' } }), undefined);
  assert.equal(await prepare({ ...launch, args: ['acp', '--process-per-session'] }), undefined);
  await pool.stop('acp:agy');
  assert.notEqual(await prepare(launch), shared);
});

test('OpenCode custom environment is independent from native auth and survives channel deselection', async t => {
  const dataRoot = await mkdtemp(join(tmpdir(), 'pua-open-'));
  t.after(() => rm(dataRoot, { recursive: true, force: true }));
  const backendId = 'acp:opencode';
  const channel = { id: 'relay', transport: 'direct', endpoints: { openai: 'https://example.org' }, models: ['demo'] };
  const env = resolveAcpChannelEnv({ backendId, dataRoot, channel, key: 'test' });
  const config = JSON.parse(await readFile(env.OPENCODE_CONFIG, 'utf8'));
  assert.deepEqual(config.enabled_providers, ['pua-relay']);
  assert.ok(env.XDG_DATA_HOME.startsWith(join(dataRoot, 'backends')));
  assert.equal(env.OPENCODE_SERVER_PASSWORD, undefined);
  const pool = new SharedAcp();
  assert.equal(await pool.prepare(backendId, { command: 'opencode', args: ['acp'], env }, Connection, dataRoot), undefined);
  syncAcpChannelFiles(dataRoot, backendId, undefined);
  assert.equal(resolveAcpChannelEnv({ backendId, dataRoot, channel, key: 'test' }).XDG_DATA_HOME, env.XDG_DATA_HOME);
});

test('AGY maintenance waits for native turns and reloads only a running server',
  { skip: process.platform === 'win32' }, async t => {
    const root = await mkdtemp(join(tmpdir(), 'pua-native-'));
    t.after(() => rm(root, { recursive: true, force: true }));
    const agy = join(root, 'agy');
    await writeFile(agy, `#!/bin/sh
test "$AGY_ENABLE_SHARED_SERVER" = 1 && test -z "$GEMINI_API_KEY" || exit 1
if [ "$2" = status ]; then
  echo "Status: $STATE"
  echo "Active turns: $TURNS"
elif [ "$2" = restart ]; then
  echo "$3" > "$HOME/restart"
fi
`, { mode: 0o700 });
    const env = { HOME: root, STATE: 'running', TURNS: '0', GEMINI_API_KEY: 'test' };
    assert.equal(await inspectAgy(agy, { ...env, STATE: 'inactive' }), undefined);
    await assert.rejects(inspectAgy(agy, { ...env, TURNS: '1' }), { code: 'agent-busy' });
    const sync = await inspectAgy(agy, env);
    await sync({});
    assert.equal((await readFile(join(root, 'restart'), 'utf8')).trim(), '--wait');
  });

test('OpenCode native attach requires an authenticated loopback listener and detects external turns',
  { skip: process.platform === 'win32' }, async t => {
    const root = await mkdtemp(join(tmpdir(), 'pua-native-'));
    t.after(() => rm(root, { recursive: true, force: true }));
    const listener = await openCodeListener(root);
    t.after(() => listener.close());
    const { env, args } = listener.launch({ env: {} });
    assert.equal((await stat(join(root, 'native'))).mode & 0o777, 0o700);
    assert.equal(args.includes(env.OPENCODE_SERVER_PASSWORD), false);
    const read = async () => {
      let data = '';
      for await (const chunk of connect(join(root, 'native', (await readdir(join(root, 'native')))[0]))) data += chunk;
      return data;
    };
    let protectedRoute = false, busy = true;
    const api = createServer((req, res) => {
      if (!req.headers.authorization && protectedRoute) return res.writeHead(401).end();
      res.end(JSON.stringify(busy ? { test: { type: 'busy' } } : {}));
    });
    api.listen(Number(args.at(-1)), '127.0.0.1');
    await once(api, 'listening');
    t.after(() => api.close());
    assert.equal(await read(), '');
    protectedRoute = true;
    assert.ok(JSON.parse(await read()).password === env.OPENCODE_SERVER_PASSWORD);
    assert.equal(await listener.idle(), false);
    busy = false;
    assert.equal(await listener.idle(), true);
  });

test('disposing a shared Codex session detaches while the native CLI turn continues', async () => {
  const { codexBackend } = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const calls = [];
  let client;
  const hub = {
    async call(method) {
      calls.push(method);
      if (method === 'thread/resume') return {
        thread: { id: 'thread', turns: [] }, initialTurnsPage: { data: [], nextCursor: null },
      };
      return {};
    },
    attach(_, sink) { client = sink; return () => {}; },
    onGlobalRequest() {},
    onGlobal() { return () => {}; },
  };
  const cwd = process.cwd();
  const session = await codexBackend.open({ kind: 'resume', sessionId: 'thread', cwd }, {
    cwd, locale: () => 'en', debug() {},
    sharedCodex: async () => ({ hub, release: () => calls.push('release') }),
  }, { executable: { path: 'codex', version: '0.180.0' }, env: { HOME: cwd } });
  assert.ok(!calls.includes('model/list'), 'native resume should not wait for optional model discovery');
  client.notification('turn/started', { threadId: 'thread', turn: { id: 'turn', status: 'inProgress', items: [] } });
  assert.equal(session.status, 'running');
  await session.dispose();
  assert.ok(!calls.includes('turn/interrupt'));
  assert.deepEqual(calls.slice(-2), ['thread/unsubscribe', 'release']);
});

test('Codex discovers service tier commands and executes them through native submit', async () => {
  const { codexBackend } = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const calls = [];
  let skillReads = 0;
  let turn;
  let client;
  const hub = {
    async call(method, args) {
      if (method === 'thread/resume') return {
        model: 'test-model', serviceTier: 'priority',
        thread: { id: 'thread', turns: [] }, initialTurnsPage: { data: [], nextCursor: null },
      };
      if (method === 'model/list') return { data: [
        { model: 'test-model', serviceTiers: [{ id: 'priority', name: 'Fast' }] },
        { model: 'other', serviceTiers: [{ id: 'test-tier', name: 'Economy' }] },
      ] };
      if (method === 'skills/list') {
        skillReads++;
        return { data: [{ skills: [
          { name: 'fast', path: '/fast/SKILL.md' },
          { name: 'sample', path: '/sample/SKILL.md' },
          { name: 'disabled', path: '/disabled/SKILL.md', enabled: false },
        ] }] };
      }
      if (method === 'turn/start') {
        turn = args;
        return { turn: { id: 'turn' } };
      }
      if (method === 'thread/settings/update') calls.push(args);
      return {};
    },
    attach(_, sink) { client = sink; return () => {}; },
    onGlobalRequest() {},
    onGlobal() { return () => {}; },
  };
  const cwd = process.cwd();
  const session = await codexBackend.open({ kind: 'resume', sessionId: 'thread', cwd }, {
    cwd, locale: () => 'en', debug() {}, sharedCodex: async () => ({ hub, release() {} }),
  }, { executable: { path: 'codex', version: '0.180.0' }, env: { HOME: cwd } });
  try {
    const { models, commands } = session.capabilities;
    const changes = [];
    session.subscribe(events => {
      for (const event of events) if (event.type === 'commands.changed') changes.push(event.commands);
    });
    const latest = async () => {
      await new Promise(resolve => setImmediate(resolve));
      return changes.at(-1).filter(c => c.active !== undefined).map(c => [c.name, c.active]);
    };
    const run = text => session.submit({ text, clientMessageId: text }, 'turn');
    const find = async name => (await commands.list()).find(c => c.name === name);
    assert.match((await find('fast')).description, /^On/);
    assert.equal((await find('fast')).active, true);
    assert.equal((await run('/fast invalid')).accepted, false);
    assert.equal((await run('/fast off')).accepted, true);
    assert.deepEqual(await latest(), [['fast', false]]);
    assert.match((await find('fast')).description, /^Off/);
    assert.equal((await run('/fast on')).accepted, true);
    assert.deepEqual(await latest(), [['fast', true]]);
    assert.deepEqual(calls, [{ threadId: 'thread', serviceTier: null }, { threadId: 'thread', serviceTier: 'priority' }]);
    client.notification('thread/settings/updated', { threadId: 'thread', threadSettings: { serviceTier: null } });
    assert.deepEqual(await latest(), [['fast', false]]);
    assert.equal(skillReads, 1);
    assert.match((await find('fast')).description, /^Off/);
    await models.set({ model: 'other' });
    assert.deepEqual(await latest(), [['economy', false]]);
    assert.equal(await find('fast'), undefined);
    assert.ok(await find('economy'));
    assert.equal((await run('/economy')).accepted, true);
    assert.deepEqual(await latest(), [['economy', true]]);
    assert.deepEqual(calls.at(-1), { threadId: 'thread', serviceTier: 'test-tier' });
    assert.deepEqual((await commands.list()).filter(c => c.name.startsWith('$')).map(c => c.name), ['$fast', '$sample']);
    assert.equal(await find('sample'), undefined);
    const text = '请 $sample 再 $fast $sample $disabled $UNKNOWN';
    assert.equal((await run(text)).accepted, true);
    assert.deepEqual(turn.input, [
      { type: 'text', text, text_elements: [] },
      { type: 'skill', name: 'sample', path: '/sample/SKILL.md' },
      { type: 'skill', name: 'fast', path: '/fast/SKILL.md' },
    ]);
  } finally { await session.dispose(); }
});

test('Codex retry, login, context and quota notices stay English across clients', async t => {
  const { codexBackend } = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const cwd = process.cwd();
  async function open(id, lang) {
    let client;
    const hub = {
      async call(method) {
        if (method === 'thread/resume') return {
          thread: { id, turns: [] }, initialTurnsPage: { data: [], nextCursor: null },
        };
        return {};
      },
      attach(_, sink) { client = sink; return () => {}; },
      onGlobalRequest() {},
      onGlobal() { return () => {}; },
    };
    const session = await codexBackend.open({ kind: 'resume', sessionId: id, cwd }, {
      cwd, locale: () => lang, debug() {}, sharedCodex: async () => ({ hub, release() {} }),
    }, { executable: { path: 'codex', version: '0.180.0' }, env: { HOME: cwd } });
    t.after(() => session.dispose());
    const events = [];
    session.subscribe(batch => events.push(...batch));
    return async () => {
      client.notification('error', { threadId: id, turnId: id, willRetry: true, error: { message: 'Reconnecting... 5/5' } });
      for (const [category, hint] of [['unauthorized', 'auth'], ['usageLimitExceeded', 'limit'], ['contextWindowExceeded', 'context']]) {
        const turn = { id: category, items: [] };
        client.notification('turn/started', { threadId: id, turn: { ...turn, status: 'inProgress' } });
        client.notification('turn/completed', { threadId: id, turn: {
          ...turn, status: 'failed', error: { message: '原始错误', codexErrorInfo: category },
        } });
        const entry = events.find(e => e.key === 'codex-hint:' + hint);
        assert.doesNotMatch(entry.text, /\p{Script=Han}/u);
        assert.match(entry.localizedText.zh, /\p{Script=Han}/u);
      }
      const connection = () => events.findLast(e => e.key === 'codex-connection');
      client.connectionLost(Error('disconnected'), false);
      assert.match(connection().text, /reconnecting/i);
      client.connectionRestored();
      await new Promise(resolve => setImmediate(resolve));
      assert.equal(connection().level, 'info');
      assert.doesNotMatch(connection().text, /\p{Script=Han}/u);
      client.connectionLost(Error('ENOENT'), true);
      assert.match(connection().text, /cannot start: ENOENT/);
      return events.find(e => e.key === 'retry:' + id);
    };
  }
  const first = await open('first', 'en');
  const second = await open('second', 'zh');
  for (const notice of await Promise.all([first(), second()])) {
    assert.match(notice.text, /Codex is retrying: Reconnecting\.\.\. 5\/5/);
    assert.match(notice.localizedText.zh, /正在重试.*Reconnecting\.\.\. 5\/5/);
  }
});

test('concurrent ACP opens only multiplex within the same workspace, and retire independently', async t => {
  const root = await mkdtemp(join(tmpdir(), 'pua-pool-'));
  const pool = new SharedAcp();
  t.after(async () => { await pool.dispose(); await rm(root, {recursive:true,force:true}); });
  for (const command of ['agy','opencode']) {
    const id = 'acp:' + command;
    const open = cwd => pool.prepare(id, {command, args:['acp'], cwd,
      env: {GEMINI_API_KEY:'',GOOGLE_GEMINI_BASE_URL:'',OPENCODE_CONFIG:'',OPENCODE_AUTH_CONTENT:'',
        OPENCODE_CONFIG_CONTENT:'',PUA_OPENCODE_API_KEY:''}}, Connection, root);
    const [a, b, again] = await Promise.all([open('/work/one'),open('/work/two'),open('/work/one/.')]);
    assert.equal(a, again);
    assert.notEqual(a,b);
    const events = [];
    const left = a({notification() { events.push('one'); }, exit() {}});
    const right = b({notification() { events.push('two'); }, exit() {}});
    for (const client of [left, right]) await client.request('session/load', {sessionId:'same'});
    assert.deepEqual(events, ['one','two']);
    if (command === 'opencode') assert.equal((await readdir(join(root,'native'))).length, 2);
    await left.close();
    if (command === 'agy') assert.notEqual(await open('/work/one'), a);
    assert.equal(await open('/work/two'),b);
    assert.equal(right.alive,true);
    await pool.stop(id);
    assert.equal(right.alive,false);
  }
});

test('shared ACP delivers early commands once to the correct new session, even with reversed replies', async () => {
  const start = new Map();
  class Early extends Connection {
    async request(method, { name }, receive) {
      const latch = Promise.withResolvers();
      start.set(name, latch);
      await latch.promise;
      receive({ sessionId: name });
    }
  }
  const { attach, connection } = multiplex({}, Early);
  const events = [];
  const open = name => attach({
    notification: (_, params) => events.push([name, params.update.availableCommands[0].name]),
    exit() {},
  }).request('session/new', { name }, () => events.push(name));
  const send = (sessionId, name) => connection.handlers.notification('session/update', {
    sessionId, update: { sessionUpdate: 'available_commands_update', availableCommands: [{ name }] },
  });
  const a = open('A'), b = open('B');
  send('A', 'one');
  send('B', 'two');
  send('A', 'three');
  send('C', 'unowned');
  start.get('B').resolve();
  await b;
  start.get('A').resolve();
  await a;
  const c = open('C');
  start.get('C').resolve();
  await c;
  assert.deepEqual(events, ['B', ['B','two'], 'A', ['A','one'], ['A','three'], 'C']);
});
