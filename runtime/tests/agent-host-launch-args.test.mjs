import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, rm, stat } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { launchOptions, parseLaunchArgs } from '../agent-host/lib/agents/launch-args.js';

const example = '--sandbox danger-full-access \\\n  -c "sqlite_home=\\"$HOME/.codex-sqlite-local\\""';

test('per-host launch arguments round trip, clear and reject invalid edits before replacing a saved value', async t => {
  const root = await mkdtemp(join(tmpdir(), 'pua-launch-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const api = dataRoot => {
    const hub = new AgentHub({ dataRoot });
    t.after(() => hub.dispose());
    return createAgentCommands(hub)['backend-launch-args'];
  };
  const cmd = api(root);
  const backend = 'codex';
  assert.deepEqual(await cmd({ backend, args: example }), { args: example });
  assert.deepEqual(await cmd({ backend: 'claude' }), { args: '' });
  assert.deepEqual(await api(join(root, 'second'))({ backend }), { args: '' });
  await assert.rejects(cmd({ backend, args: '"oops' }), { code: 'bad-request' });
  await assert.rejects(cmd({ backend: 'no-such-agent', args: 'x' }), { code: 'unknown-backend' });
  if (process.platform !== 'win32') assert.equal((await stat(join(root, 'launch-args.json'))).mode & 0o777, 0o600);
  const next = api(root);
  assert.deepEqual(await next({ backend }), { args: example });
  assert.deepEqual(await next({ backend, args: '' }), { args: '' });
  assert.deepEqual(await api(root)({ backend }), { args: '' });
});

test('Codex app-server reads sandbox_mode and receives one quoted sqlite override, without evaluating shell expressions', () => {
  assert.deepEqual(parseLaunchArgs(example, '/home/test user'), [
    '--sandbox', 'danger-full-access', '-c', 'sqlite_home="/home/test user/.codex-sqlite-local"',
  ]);
  assert.deepEqual(launchOptions('codex', example).launchArgs, [
    '--sandbox', 'danger-full-access', '-c', 'sandbox_mode="danger-full-access"', '-c',
    'sqlite_home="' + homedir() + '/.codex-sqlite-local"',
  ]);
  assert.deepEqual(parseLaunchArgs("'' '$HOME' ~/foo \"$(touch bad)\" a\\ b"), ['', '$HOME', homedir()+'/foo', '$(touch bad)', 'a b']);
  assert.deepEqual(launchOptions('codex', ''), {});
  assert.deepEqual(launchOptions('acp:agy', '--mode auto'), { launchArgs: ['--mode', 'auto'] });
});

test('Claude SDK keeps its own launch command, working directory and repeated options', async () => {
  const { configureClaudeSdk } = launchOptions('claude', '--add-dir "one two" --add-dir three');
  const sdk = configureClaudeSdk({ query: ({ options }) => options });
  const opts = sdk.query({ options: { model: 'test' } });
  assert.equal(opts.model, 'test');
  const child = opts.spawnClaudeCodeProcess({
    command: process.execPath, args: ['-e', 'console.log(JSON.stringify(process.argv.slice(1)))', '--'],
    cwd: tmpdir(), env: process.env,
  });
  let out = '';
  child.stdout.on('data', b => out += b);
  assert.equal((await once(child, 'close'))[0], 0);
  assert.deepEqual(JSON.parse(out), ['--add-dir', 'one two', '--add-dir', 'three']);
});

test('the packaged adapters advertise PUA and offer commands accepted by its CLI', async () => {
  const { codexBackend, claudeBackend } = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  for (const backend of [codexBackend, claudeBackend]) {
    assert.equal(backend.launch.resumeCommand('sample'), 'pua attach --agent ' + backend.id + ' --session sample');
  }
  const { readFile } = await import('node:fs/promises');
  const source = await readFile(new URL('../agent-host/lib/vendor/agent-backends/agent-backends.mjs', import.meta.url), 'utf8');
  assert.equal(source.includes('clientInfo: { name: "pua", title: "PUA"'), true);
  assert.equal(source.includes('CLAUDE_AGENT_SDK_CLIENT_APP = `pua/'), true);
  assert.equal(source.split('\n').some(line => !line.startsWith('//') && /dsh-tui/i.test(line)), false);
});
