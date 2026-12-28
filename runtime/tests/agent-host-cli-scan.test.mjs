import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import {
  CliEnvironmentManager,
  dedupePathEntries,
  injectNodeDir,
  normalizeEnv,
  readPosixLoginShellEnv,
  resolveCliEnvironment,
  splitPathEnv,
} from '../agent-host/lib/agents/cli-env.js';
import { CliPaths, normalizeOverridePath } from '../agent-host/lib/agents/cli-paths.js';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/pua-bridge/lib/agents/hub.js';
import { createAgentCommands as hostCommands } from '../agent-host/lib/agents/commands.js';
import { createAgentCommands as bridgeCommands } from '../bridge/pua-bridge/lib/agents/commands.js';
import { createAgentRoutes as hostRoutes } from '../agent-host/lib/agents/routes.js';
import { createAgentRoutes as bridgeRoutes } from '../bridge/pua-bridge/lib/agents/routes.js';
import { findDsh } from '../agent-host/lib/dsh.js';
import { managerCommand } from '../agent-host/lib/agents/package-install.js';
import { codexBackend, createAcpBackend } from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';

const WINDOWS = process.platform === 'win32';

function makeTempDir(t, prefix = 'cli-scan-test-') {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  t.after(() => rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }));
  return dir;
}

function fakeChildProcess({ stdout = '', exitCode = 0, delayMs = 0, error } = {}) {
  const child = new EventEmitter();
  child.pid = 424242;
  child.stdout = new EventEmitter();
  child.kill = () => {};
  setTimeout(() => {
    if (error) {
      child.emit('error', error);
      return;
    }
    if (stdout) child.stdout.emit('data', Buffer.from(stdout, 'utf8'));
    child.emit('close', exitCode);
  }, delayMs);
  return child;
}


test('a real ACP version timeout still prepares its catalog', async t => {
  const cwd = makeTempDir(t);
  const backend = createAcpBackend({
    key: 'slow', label: 'Slow', command: process.execPath, args: [],
    versionArgs: ['-e', 'setTimeout(() => {}, 30000)'],
  });
  const row = await backend.detect({ cwd, env: { HOME: cwd }, debug() {} });
  assert.equal(row.status, 'degraded');
  assert.equal(row.installed, true);
  assert.equal(typeof backend.catalog.list, 'function');
});

test('standalone Codex reads its own release version and ignores an unrelated manifest', async t => {
  const cwd = makeTempDir(t);
  mkdirSync(join(cwd, 'bin'));
  const executableOverride = join(cwd, 'bin/codex');
  writeFileSync(executableOverride, '#!/bin/sh\necho codex-cli 0.181.0\n', { mode: 0o700 });
  const host = { cwd, env: { HOME: cwd, CODEX_HOME: cwd }, executableOverride, locale: () => 'en', debug() {} };
  for (const variant of ['codex', 'other']) {
    writeFileSync(join(cwd, 'codex-package.json'), JSON.stringify({ variant, entrypoint: 'bin/codex', version: '0.179.0' }));
    assert.equal((await codexBackend.detect(host)).version, variant === 'codex' ? '0.179.0' : '0.181.0');
  }
});

test('splitPathEnv strips matching quotes and drops empty entries on Linux', () => {
  assert.deepEqual(
    splitPathEnv('"/opt/my bin"::/usr/local/bin:\'/home/user/a b\'', 'linux'),
    ['/opt/my bin', '/usr/local/bin', '/home/user/a b'],
  );
});

test('dedupePathEntries normalizes trailing slashes while preserving root', () => {
  assert.deepEqual(
    dedupePathEntries(['/usr/local/bin/', '/usr/local/bin', '/', '/opt/bin'], 'linux'),
    ['/usr/local/bin/', '/', '/opt/bin'],
  );
});

test('normalizeEnv replaces PATH and supports unsetting', () => {
  const merged = normalizeEnv({ PATH: '/old', KEEP: '1', DROP: 'x' }, { PATH: '/new', DROP: undefined });
  assert.equal(merged.PATH, '/new');
  assert.equal(merged.KEEP, '1');
  assert.equal(Object.hasOwn(merged, 'DROP'), false);
});

test('injectNodeDir appends bundled node directory without duplicating existing entry', () => {
  assert.equal(injectNodeDir({ PATH: '/usr/bin:/app/bin' }, '/app/bin/node').PATH, '/usr/bin:/app/bin');
});

test('real login shell returns proxy settings without embedding the probe delimiter', { skip: process.platform === 'win32' }, async t => {
  const home = makeTempDir(t, 'pua-probe-');
  writeFileSync(join(home, '.bashrc'), 'export HTTPS_PROXY=http://localhost:4567\n');
  writeFileSync(join(home, '.bash_profile'), '. ~/.bashrc\n');
  const { env, delta } = await resolveCliEnvironment({
    baseEnv: { SHELL: '/bin/bash', HOME: home, PATH: '/usr/bin:/bin' }, home,
  });
  assert.equal(env.HTTPS_PROXY, 'http://localhost:4567');
  assert.equal(delta.HTTPS_PROXY, env.HTTPS_PROXY);
  assert.equal(env.PUA_ENV_MARK, undefined);
});

test('readPosixLoginShellEnv whitelists shell, falls back from -ilc to -lc, and strips MOTD banners', async () => {
  const calls = [];
  const probed = await readPosixLoginShellEnv({
    baseEnv: { SHELL: '/bin/zsh', PATH: '/usr/bin' },
    home: '/Users/tester',
    execPath: '/app/node/bin/node',
    platform: 'linux',
    spawnImpl: (shell, args, opts) => {
      calls.push({ shell, args: args.slice(0, -1), detached: opts.detached, probeFlag: opts.env.PUA_SHELL_PROBE });
      const mark = opts.env.PUA_ENV_MARK;
      if (args.includes('-i')) return fakeChildProcess({ stdout: 'Welcome to zsh!\n', exitCode: 1 });
      const payload = JSON.stringify({ PATH: '/opt/homebrew/bin:/Users/tester/.local/bin', VOLTA_HOME: '/Users/tester/.volta', SHLVL: '2', PUA_SHELL_PROBE: '1' });
      return fakeChildProcess({ stdout: `Banner line\n${mark}${payload}${mark}\ntrailing noise\n`, exitCode: 0 });
    },
  });

  assert.equal(calls.length, 2);
  assert.equal(calls[0].shell, '/bin/zsh');
  assert.deepEqual(calls[0].args, ['-i', '-l', '-c']);
  assert.equal(calls[0].detached, true);
  assert.equal(calls[0].probeFlag, '1');
  assert.deepEqual(calls[1].args, ['-l', '-c']);
  assert.equal(probed.PATH, '/opt/homebrew/bin:/Users/tester/.local/bin');
  assert.equal(probed.VOLTA_HOME, '/Users/tester/.volta');
  assert.equal(Object.hasOwn(probed, 'SHLVL'), false);
  assert.equal(Object.hasOwn(probed, 'PUA_SHELL_PROBE'), false);

  const badShellCalls = [];
  await readPosixLoginShellEnv({
    baseEnv: { SHELL: '/usr/local/bin/evil-shell' },
    home: '/home/tester',
    execPath: '/app/node',
    platform: 'linux',
    spawnImpl: (shell, args) => {
      badShellCalls.push(shell);
      return fakeChildProcess({ stdout: '', exitCode: 1 });
    },
  });
  assert.equal(badShellCalls[0], '/bin/sh');
});

test('CliEnvironmentManager caches login shell probes and refreshes on demand', async () => {
  let calls = 0;
  const manager = new CliEnvironmentManager({
    spawnImpl: (_, args, opts) => {
      calls++;
      const mark = opts.env.PUA_ENV_MARK;
      return fakeChildProcess({stdout: mark + '{"PATH":"/bin"}' + mark, exitCode: 0});
    },
  });
  await manager.resolve({baseEnv:{PATH:'/bin'}});
  await manager.resolve({baseEnv:{PATH:'/bin'}});
  assert.equal(calls, 1);
  await manager.resolve({baseEnv:{PATH:'/bin'}, refresh:true});
  assert.equal(calls, 2);
});

test('PUA_NO_HOST_ENV_PROBE skips shell probes while keeping bundled Node', async () => {
  const result = await resolveCliEnvironment({baseEnv: {PUA_NO_HOST_ENV_PROBE:'1',PATH:'/bin'},execPath:'/app/bin/node'});
  assert.equal(result.env.PATH, '/bin:/app/bin');
});

test('normalizeOverridePath validates input and CliPaths persists atomically', async t => {
  assert.equal(normalizeOverridePath(null), null);
  assert.equal(normalizeOverridePath('   '), null);
  assert.equal(normalizeOverridePath('  "C:\\My Tools\\claude.exe"  '), 'C:\\My Tools\\claude.exe');
  assert.throws(() => normalizeOverridePath('C:\\bad\0path'), { code: 'bad-request' });
  assert.throws(() => normalizeOverridePath('C:\\bad\npath'), { code: 'bad-request' });
  assert.throws(() => normalizeOverridePath('x'.repeat(4097)), { code: 'bad-request' });
  assert.throws(() => normalizeOverridePath(123), { code: 'bad-request' });

  const root = makeTempDir(t, 'cli-paths-');
  const store = new CliPaths(root);
  assert.equal(await store.set('claude', '"C:\\Bin\\claude.exe"'), 'C:\\Bin\\claude.exe');
  assert.equal(store.getSync('claude'), 'C:\\Bin\\claude.exe');

  const reloaded = new CliPaths(root);
  assert.equal(reloaded.getSync('claude'), 'C:\\Bin\\claude.exe');
  assert.deepEqual(await reloaded.all(), { claude: 'C:\\Bin\\claude.exe' });

  assert.equal(await reloaded.set('claude', ''), null);
  assert.equal(reloaded.getSync('claude'), undefined);
  assert.deepEqual(JSON.parse(readFileSync(join(root, 'cli-paths.json'), 'utf8')), {});
});


function makeHubFixture(t, Hub, commandsFactory, routesFactory, {
  presets,
  detectImpl,
  locateImpl,
  readPackageVersion,
  invalidateScanCache,
  cliEnv,
} = {}) {
  const root = makeTempDir(t, 'hub-scan-');
  const detectCalls = [];
  const openCalls = [];
  const specs = new Map();

  const makeBackend = (id, label, spec) => ({
    id,
    descriptor: { label },
    async detect(host) {
      detectCalls.push({ id, host, command: spec?.command });
      if (detectImpl) return detectImpl(id, host, spec);
      return { installed: id === 'codex', version: id === 'codex' ? '1.2.3' : undefined };
    },
    async open(target, host) {
      openCalls.push({ id, target, host, command: spec?.command });
      return {
        ref: { backendId: id, sessionId: 's1' },
        cwd: target.cwd ?? root,
        status: 'idle',
        capabilities: {},
        history: async () => [{ type: 'session.ready', sessionId: 's1', cwd: target.cwd ?? root }],
        subscribe: () => () => {},
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed', stillQueued: [] }),
        dispose: async () => {},
      };
    },
  });

  const module = {
    CLAUDE_SDK_VERSION: '0.9.9',
    claudeBackend: makeBackend('claude', 'Claude Code'),
    codexBackend: makeBackend('codex', 'Codex'),
    ACP_PRESETS: presets ?? [{ key: 'opencode', label: 'OpenCode', command: 'opencode', args: ['--acp'] }],
    createAcpBackend: spec => {
      specs.set(`acp:${spec.key}`, spec);
      return makeBackend(`acp:${spec.key}`, spec.label, spec);
    },
    useClaudeSdkModule() {},
    closeAllCodexHubs() {},
    ...(locateImpl ? { locateExecutable: locateImpl } : {}),
    ...(readPackageVersion ? { readPackageVersion } : {}),
    ...(invalidateScanCache ? { invalidateScanCache } : {}),
  };

  const stubCliEnv = cliEnv ?? new CliEnvironmentManager({
    home: root,
    execPath: process.execPath,
  });

  const hub = new Hub({
    dataRoot: root,
    load: async () => module,
    cliEnv: stubCliEnv,
  });
  t.after(() => hub.dispose());

  let lastReply;
  const route = routesFactory({
    getHub: () => hub,
    send: (_res, status, body) => { lastReply = { status, body }; },
  });
  t.after(() => route.dispose());

  return {
    root,
    hub,
    module,
    commands: commandsFactory(hub),
    route,
    getReply: () => lastReply,
    detectCalls,
    openCalls,
    specs,
  };
}

for (const [name, Hub, commandsFactory, routesFactory] of [
  ['host', HostHub, hostCommands, hostRoutes],
  ['bridge', BridgeHub, bridgeCommands, bridgeRoutes],
]) {
  test(`${name}: transient probes retain every installed harness, then recover without a manual scan`, async t => {
    const presets = ['agy', 'opencode', 'pi', 'kimi', 'zcode', 'dsh', 'custom-demo']
      .map(key => ({ key, command: key, label: key, args: [] }));
    const ids = ['claude', 'codex', ...presets.map(p => 'acp:' + p.key)];
    let timeout = false;
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      presets,
      detectImpl: async () => ({
        executablePath: process.execPath, cliFound: true,
        ...timeout ? { installed: false, status: 'broken', diagnostic: 'Version check timed out after 10s' }
          : { installed: true, version: '1.0.0', auth: 'ok' },
      }),
    });
    const list = (refresh = false) => f.hub.list({ refresh, only: refresh ? ids : [] });
    await list(true);
    t.mock.timers.enable({ apis: ['setTimeout'] });
    timeout = true;
    const result = await list(true);
    for (const id of ids) {
      const row = result.find(b => b.id === id);
      assert.equal(row.installed, true, id);
      assert.equal(row.status, 'degraded', id);
      assert.equal(row.version, '1.0.0');
      assert.equal(row.auth, 'ok');
      if (row.kind === 'acp') assert.equal(row.resumable, true);
      assert.equal(row.install, undefined);
    }
    const recovered = new Set();
    const done = Promise.withResolvers();
    f.hub.onChange(({ backend, catalog }) => {
      if (catalog) recovered.add(backend);
      if (recovered.size === ids.length) done.resolve();
    });
    timeout = false;
    t.mock.timers.tick(5000);
    await done.promise;
    for (const row of await list()) {
      assert.equal(row.status, 'ready', row.id);
      assert.equal(row.diagnostic, undefined);
    }
    t.mock.timers.tick(60000);
    assert.equal(f.detectCalls.length, ids.length * 3);
  });

  test(`${name}: a first probe timeout is distinct from an invalid or removed executable`, async t => {
    let result = { installed: false, status: 'broken', cliFound: true, diagnostic: 'Version check timed out after 10s' };
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      detectImpl: async () => ({ ...result, executablePath: process.execPath }),
    });
    t.mock.timers.enable({ apis: ['setTimeout'] });
    const read = async () => (await f.hub.list({ refresh: true, only: ['codex'] })).find(b => b.id === 'codex');
    const missingSdk = (await f.hub.list({ only: ['claude'] })).find(b => b.id === 'claude');
    assert.equal(missingSdk.status, 'needs-component');
    assert.equal(missingSdk.installed, false);
    let rows = [{ id: 'retained' }];
    f.module.codexBackend.catalog = { async list() { return rows; } };
    await f.hub.sessions('codex');
    rows = [];
    assert.equal((await read()).status, 'degraded');
    assert.deepEqual((await f.hub.sessions('codex')).map(row => row.id), ['retained']);
    result = { ...result, diagnostic: 'Permission denied executing binary (EACCES)' };
    assert.equal((await read()).installed, false);
    result = { installed: false, status: 'not-installed', cliFound: false };
    assert.equal((await read()).installed, false);
    t.mock.timers.tick(60000);
    assert.equal(f.detectCalls.length, 4);
  });

  test(`${name}: sidebar cache drops an externally removed executable and probes only that agent`, async t => {
    let installed = true;
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      detectImpl: async id => id === 'acp:opencode' && installed ? { installed, executablePath: path } : { installed: false },
    });
    const path = join(f.root, 'opencode');
    writeFileSync(path, 'fixture');
    const read = async only => (await f.commands.list({ only })).backends.find(b => b.id === 'acp:opencode');
    assert.equal((await read(['acp:opencode'])).installed, true);
    assert.equal((await read([])).installed, true);
    installed = false;
    rmSync(path);
    assert.equal((await read([])).unknown, true);
    assert.equal((await read(['acp:opencode'])).status, 'not-installed');
    assert.deepEqual(f.detectCalls.map(b => b.id), ['acp:opencode', 'acp:opencode']);
  });

  test(`${name}: mode=fast locates binaries without running detect(), distinguishes checking/needs-component/not-installed, and does not poison full cache`, async t => {
    const locatedMap = {
      claude: { executablePath: '/opt/bin/claude', source: 'homebrew', offPath: true },
      codex: { executablePath: '/usr/local/bin/codex', source: 'npm', offPath: false },
    };
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      locateImpl: cmd => locatedMap[cmd],
      readPackageVersion: path => (path.includes('codex') ? '0.177.4' : undefined),
    });

    const url = new URL('http://fixture/pua/v1/agent-backends?mode=fast');
    await f.route.handle({ method: 'GET' }, {}, url.pathname, url);
    assert.equal(f.getReply().status, 200);
    assert.equal(f.detectCalls.length, 0, 'fast mode must not spawn backend.detect()');
    const byId = Object.fromEntries(f.getReply().body.backends.map(b => [b.id, b]));
    assert.equal(byId.claude.status, 'needs-component');
    assert.equal(byId.claude.cliFound, true);
    assert.equal(byId.claude.executablePath, '/opt/bin/claude');
    assert.equal(byId.claude.source, 'homebrew');
    assert.equal(byId.claude.offPath, true);
    assert.deepEqual(byId.claude.install, { kind: 'claude-sdk', version: '0.9.9' });

    assert.equal(byId.codex.status, 'checking');
    assert.equal(byId.codex.cliFound, true);
    assert.equal(byId.codex.executablePath, '/usr/local/bin/codex');
    assert.equal(byId.codex.version, '0.177.4');
    assert.equal(byId.codex.install, undefined, 'checking must not flash an install button');

    assert.equal(byId['acp:opencode'].status, 'not-installed');
    assert.equal(byId['acp:opencode'].cliFound, false);

    const full = await f.commands.list({});
    assert.equal(f.detectCalls.length, 3);
    assert.equal(full.backends.find(b => b.id === 'codex').status, 'ready');

    const warmFast = await f.commands.list({ mode: 'fast' });
    assert.equal(f.detectCalls.length, 3);
    assert.equal(warmFast.backends.find(b => b.id === 'codex').status, 'ready');

    await f.route.handle({ method: 'GET' }, {}, '/pua/v1/agent-backends', new URL('http://fixture/pua/v1/agent-backends?mode=bogus'));
    assert.equal(f.getReply().status, 400);
    assert.equal(f.getReply().body.error.code, 'bad-request');
  });

  test(`${name}: detect() exceptions and timeouts surface broken status, diagnostic, and executablePath instead of silent not-installed`, async t => {
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      locateImpl: cmd => (cmd === 'codex' ? { executablePath: '/bin/codex', source: 'npm', offPath: false } : undefined),
      detectImpl: async id => {
        if (id === 'codex') throw new Error('EACCES: permission denied spawning codex');
        return { installed: false };
      },
    });

    const { backends } = await f.commands.list({ only: ['codex'] });
    const codex = backends.find(b => b.id === 'codex');
    assert.equal(codex.installed, false);
    assert.equal(codex.status, 'broken');
    assert.equal(codex.cliFound, true);
    assert.equal(codex.executablePath, '/bin/codex');
    assert.match(codex.diagnostic, /EACCES/);
    assert.match(codex.hint, /EACCES/);
  });

  test(`${name}: backend-path-set persists override, re-detects immediately, applies to open() and login, and clears cleanly`, async t => {
    let invalidated = 0;
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      invalidateScanCache: () => { invalidated += 1; },
      locateImpl: (cmd, opts) => {
        const target = opts?.executableOverride ?? cmd;
        return target.includes('custom-opencode') ? { executablePath: target, source: 'path', offPath: false } : undefined;
      },
      detectImpl: async (id, host, spec) => {
        if (id === 'acp:opencode' && spec.command.includes('custom-opencode')) {
          return { installed: true, version: '2.0.0', executablePath: spec.command, source: 'override' };
        }
        if (id === 'codex' && host.executableOverride) {
          return { installed: true, version: '0.999.0', executablePath: host.executableOverride, source: 'override' };
        }
        return { installed: false };
      },
    });

    const fakeBin = join(f.root, WINDOWS ? 'custom-opencode.exe' : 'custom-opencode');
    writeFileSync(fakeBin, 'stub', { mode: 0o755 });

    const setRes = await f.commands['backend-path-set']({ backend: 'acp:opencode', path: `"${fakeBin}"` });
    assert.equal(setRes.backend, 'acp:opencode');
    assert.equal(setRes.overridePath, fakeBin);
    assert.equal(setRes.item.installed, true);
    assert.equal(setRes.item.status, 'ready');
    assert.equal(setRes.item.overridePath, fakeBin);
    assert.equal(setRes.item.executablePath, fakeBin);
    assert.ok(invalidated >= 1);

    await f.hub.start({ backendId: 'acp:opencode', target: { kind: 'create', cwd: f.root } });
    assert.equal(f.openCalls.at(-1).command, fakeBin);
    assert.equal(f.openCalls.at(-1).host.executableOverride, fakeBin);

    const fakeCodex = join(f.root, WINDOWS ? 'my-codex.cmd' : 'my-codex');
    writeFileSync(fakeCodex, WINDOWS ? '@echo off\r\nexit /b 0\r\n' : '#!/bin/sh\nexit 0\n', { mode: 0o755 });
    const codexRes = await f.commands['backend-path-set']({ backend: 'codex', path: fakeCodex });
    assert.equal(codexRes.item.installed, true);
    await f.hub.start({ backendId: 'codex', target: { kind: 'create', cwd: f.root } });
    assert.equal(f.openCalls.at(-1).host.executableOverride, fakeCodex);
    assert.equal(f.openCalls.at(-1).host.env.CODEX_EXECUTABLE, fakeCodex);

    const fakeLoginCodex = join(f.root, WINDOWS ? 'login-codex.cmd' : 'login-codex');
    const loginJs = join(f.root, 'login-codex.js');
    writeFileSync(loginJs, 'if (process.argv.slice(2).join(" ") === "login status") process.exit(0); process.exit(1);\n');
    writeFileSync(
      fakeLoginCodex,
      WINDOWS ? `@ECHO off\r\n"${process.execPath}" "${loginJs}" %*\r\n` : `#!/bin/sh\nexec "${process.execPath}" "${loginJs}" "$@"\n`,
      { mode: 0o755 },
    );
    await f.commands['backend-path-set']({ backend: 'codex', path: fakeLoginCodex });
    const savedPath = process.env.PATH;
    const savedOpenAi = process.env.OPENAI_API_KEY;
    const savedCodexKey = process.env.CODEX_API_KEY;
    delete process.env.OPENAI_API_KEY;
    delete process.env.CODEX_API_KEY;
    process.env.PATH = '';
    try {
      const loginStatus = await f.hub.authBackend('codex', 'status');
      assert.equal(loginStatus.auth, 'ok');
    } finally {
      process.env.PATH = savedPath;
      if (savedOpenAi !== undefined) process.env.OPENAI_API_KEY = savedOpenAi;
      if (savedCodexKey !== undefined) process.env.CODEX_API_KEY = savedCodexKey;
    }

    const piDir = join(f.root, 'pi-bundle');
    const piEntryDir = join(piDir, 'node_modules', '@earendil-works', 'pi-coding-agent', 'dist', 'bundle');
    mkdirSync(piEntryDir, { recursive: true });
    writeFileSync(join(piEntryDir, 'cli.js'), '// stub pi sdk entry\n');
    const piAcpFile = join(piDir, WINDOWS ? 'pi-acp.cmd' : 'pi-acp');
    const piCliFile = join(piDir, WINDOWS ? 'pi.cmd' : 'pi');
    writeFileSync(piAcpFile, WINDOWS ? '@echo off\r\n' : '#!/bin/sh\n', { mode: 0o755 });
    writeFileSync(piCliFile, WINDOWS ? '@echo off\r\n' : '#!/bin/sh\n', { mode: 0o755 });
    const { AgentLogin } = await import('../agent-host/lib/agents/login.js');
    const piLogin = new AgentLogin({
      resolveOverride: id => (id === 'acp:pi' ? piAcpFile : undefined),
      resolveEnv: () => ({ PATH: '' }),
    });
    assert.equal(piLogin.installed('acp:pi'), true, 'acp:pi override pointing to pi-acp resolves sibling pi');

    await assert.rejects(f.commands['backend-path-set']({ backend: 'acp:nope', path: fakeBin }), { code: 'unknown-backend' });
    await assert.rejects(f.commands['backend-path-set']({ backend: 'codex', path: 'bad\0path' }), { code: 'bad-request' });

    const cleared = await f.commands['backend-path-set']({ backend: 'acp:opencode', path: null });
    assert.equal(cleared.overridePath, null);
    assert.equal(cleared.item.overridePath, undefined);
    assert.equal(cleared.item.installed, false);
    assert.equal(f.specs.get('acp:opencode').command, 'opencode');
  });

}


test('findDsh and managerCommand locate binaries inside quoted PATH directories with spaces', t => {
  const root = makeTempDir(t, 'quoted-path-');
  const spacedDir = join(root, 'My Spaced Tools');
  mkdirSync(spacedDir, { recursive: true });
  const dshName = WINDOWS ? 'dsh.exe' : 'dsh';
  const dshFile = join(spacedDir, dshName);
  writeFileSync(dshFile, 'stub', { mode: 0o755 });

  const foundDsh = findDsh({ home: root, env: { PATH: `"${spacedDir}"` } });
  assert.ok(foundDsh);
  assert.equal(foundDsh.file, dshFile);

  if (!WINDOWS) {
    const pnpmFile = join(spacedDir, 'pnpm');
    writeFileSync(pnpmFile, '#!/bin/sh\n', { mode: 0o755 });
    const foundMgr = managerCommand('pnpm', { env: { PATH: `"${spacedDir}"` } });
    assert.equal(foundMgr?.file, pnpmFile);
  }
});


test('agent-host and bridge lib/agents modules remain in sync', () => {
  const hostDir = new URL('../agent-host/lib/agents/', import.meta.url);
  const bridgeDir = new URL('../bridge/pua-bridge/lib/agents/', import.meta.url);
  const identical = [
    'cli-env.js',
    'cli-paths.js',
    'launch-args.js',
    'hub.js',
    'fork.js',
    'codex-preview.js',
    'image-bytes.js',
    'session-library.js',
    'commands.js',
    'login.js',
    'session-settings.js',
    'package-install.js',
    'claude-sdk.js',
    'agent-uninstall.js',
    'agent-install.js',
    'harness-updates.js',
    'harness-maintenance.js',
    'codex-maintenance.js',
    'codex-socket.js',
    'codex-runtime.js',
    'probe-health.js',
    'codex-standalone.js',
  ];
  for (const file of identical) {
    const a = readFileSync(new URL(file, hostDir), 'utf8');
    const b = readFileSync(new URL(file, bridgeDir), 'utf8');
    assert.equal(a, b, `${file} must be identical between agent-host and bridge`);
  }
  const hostRoutesBody = readFileSync(new URL('routes.js', hostDir), 'utf8').split("import { AgentError } from './hub.js';")[1];
  const bridgeRoutesBody = readFileSync(new URL('routes.js', bridgeDir), 'utf8').split("import { AgentError } from './hub.js';")[1];
  assert.ok(hostRoutesBody && bridgeRoutesBody);
  assert.equal(hostRoutesBody, bridgeRoutesBody, 'routes.js implementation must stay identical between agent-host and bridge');

  const hostBundle = readFileSync(new URL('../vendor/agent-backends/agent-backends.mjs', hostDir), 'utf8');
  const bridgeBundle = readFileSync(new URL('../vendor/agent-backends/agent-backends.mjs', bridgeDir), 'utf8');
  assert.equal(hostBundle, bridgeBundle, 'vendored agent-backends.mjs must stay identical between agent-host and bridge');
});


test('real vendored agent-backends.mjs exports discovery API and drives mode=fast + full detect + backend-path-set end to end', async t => {
  const vendor = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  for (const name of [
    'discoverExecutable',
    'discoverExecutables',
    'locateExecutable',
    'getUserBinDirs',
    'invalidateScanCache',
    'readPackageVersion',
    'isGuiExecutable',
    'splitPathEnv',
    'normalizeEnv',
  ]) {
    assert.equal(typeof vendor[name], 'function', `vendored bundle must export ${name}`);
  }

  const root = makeTempDir(t, 'vendor-e2e-');
  const fakeNpmDir = join(root, 'My Tools', 'npm');
  const codexPkgDir = join(fakeNpmDir, 'node_modules', '@openai', 'codex');
  const codexBinDir = join(codexPkgDir, 'bin');
  mkdirSync(codexBinDir, { recursive: true });
  writeFileSync(join(codexPkgDir, 'package.json'), JSON.stringify({ name: '@openai/codex', version: '0.199.1' }));
  const codexEntry = join(codexBinDir, 'codex.js');
  writeFileSync(codexEntry, 'console.log("codex-cli 0.199.1");\n', { mode: 0o755 });
  const codexLauncher = join(fakeNpmDir, WINDOWS ? 'codex.cmd' : 'codex');
  writeFileSync(
    codexLauncher,
    WINDOWS
      ? '@ECHO off\r\nnode "%~dp0node_modules\\@openai\\codex\\bin\\codex.js" %*\r\n'
      : `#!/bin/sh\nexec "${process.execPath}" "${codexEntry}" "$@"\n`,
    { mode: 0o755 },
  );

  const cliEnv = new CliEnvironmentManager({
    platform: process.platform,
    home: root,
    execPath: process.execPath,
    spawnImpl: (_shell, _args, { env }) => {
      const mark = env.PUA_ENV_MARK;
      return fakeChildProcess({ stdout: mark + JSON.stringify({ PATH: fakeNpmDir }) + mark });
    },
    runReg: async args => (args[1].startsWith('HKCU')
      ? `\r\nHKEY_CURRENT_USER\\Environment\r\n    Path    REG_SZ    "${fakeNpmDir}"\r\n`
      : ''),
    existsSync: () => false,
  });

  const savedPath = process.env.PATH;
  const savedCodexExec = process.env.CODEX_EXECUTABLE;
  delete process.env.CODEX_EXECUTABLE;
  process.env.PATH = WINDOWS ? '' : fakeNpmDir;
  t.after(() => {
    process.env.PATH = savedPath;
    if (savedCodexExec !== undefined) process.env.CODEX_EXECUTABLE = savedCodexExec;
    else delete process.env.CODEX_EXECUTABLE;
  });

  const hub = new HostHub({ dataRoot: root, cliEnv });
  t.after(() => hub.dispose());
  const commands = hostCommands(hub);

  const fast = await commands.list({ mode: 'fast', only: ['codex'] });
  const fastCodex = fast.backends.find(b => b.id === 'codex');
  assert.equal(fastCodex.status, 'checking');
  assert.equal(fastCodex.cliFound, true);
  assert.equal(fastCodex.executablePath, codexLauncher);
  assert.equal(fastCodex.version, '0.199.1');

  const full = await commands.list({ only: ['codex'] });
  const fullCodex = full.backends.find(b => b.id === 'codex');
  assert.equal(fullCodex.installed, true);
  assert.equal(fullCodex.status, 'ready');
  assert.equal(fullCodex.executablePath, codexLauncher);
  assert.equal(fullCodex.version, '0.199.1');

  const missingPath = join(root, 'does-not-exist-codex.exe');
  const broken = await commands['backend-path-set']({ backend: 'codex', path: missingPath });
  assert.equal(broken.overridePath, missingPath);
  assert.equal(broken.item.installed, false);
  assert.equal(broken.item.status, 'broken');
  assert.equal(broken.item.overridePath, missingPath);
  assert.ok(broken.item.diagnostic);

  const restored = await commands['backend-path-set']({ backend: 'codex', path: '' });
  assert.equal(restored.overridePath, null);
  assert.equal(restored.item.installed, true);
  assert.equal(restored.item.status, 'ready');
});
