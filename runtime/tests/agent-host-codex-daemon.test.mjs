// Opt in with an absolute path to a real Codex CLI. Never use the user's daemon,
// credentials or threads. Injecting history does not start a model turn.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, rm, stat, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import test from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { sharedCodex } from '../agent-host/lib/agents/codex-runtime.js';
import { daemonSettings } from '../agent-host/lib/agents/codex-socket.js';
import { acquireCodexHub, closeAllCodexHubs, codexBackend } from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';

const executable = process.env.PUA_TEST_CODEX_BIN;
for (const race of [false, true]) {
  test('resume a retained native thread ' + (race ? 'after a competing writer error' : 'directly over the control socket'),
    { skip: !executable || process.platform !== 'linux' }, async t => {
      const cwd = await mkdtemp('/tmp/pua-native-');
      const home = join(cwd, '.codex');
      const control = join(home, 'app-server-control');
      const daemon = join(home, 'app-server-daemon');
      const sock = join(control, 'app-server-control.sock');
      const env = {
        HOME: cwd, PATH: '/usr/bin:/bin', CODEX_HOME: home, CODEX_SQLITE_HOME: home,
        NO_PROXY: 'localhost,127.0.0.1', HTTPS_PROXY: 'http://127.0.0.1:1', HTTP_PROXY: 'http://127.0.0.1:1',
      };
      await mkdir(control, { recursive: true });
      await mkdir(daemon);
      const child = spawn(executable, ['app-server', '--listen', 'unix://' + sock], { env, cwd, stdio: 'ignore' });
      const done = once(child, 'exit');
      t.after(async () => {
        await closeAllCodexHubs();
        if (child.exitCode === null && child.signalCode === null) {
          child.kill();
          const timeout = setTimeout(() => child.kill('SIGKILL'), 3000);
          await done;
          clearTimeout(timeout);
        }
        await rm(cwd, { recursive: true, force: true });
      });
      await writeFile(join(daemon, 'daemon.pid'), JSON.stringify({ pid: child.pid }));
      for (let i = 0; i < 100 && !await stat(sock).catch(() => false); i++) {
        assert.equal(child.exitCode, null);
        await wait(100);
      }
      const settings = await daemonSettings({ executable, cwd, env, credentialMode: 'codex' }, home);
      const native = acquireCodexHub({ ...settings, env: { ...env, CODEX_CLIENT_ID: 'native' } }, { restartDelaysMs: [] });
      const release = native.retain();
      await native.ready;
      const { thread } = await native.call('thread/start', { cwd, persistExtendedHistory: true });
      const threadId = thread.id;
      await native.call('thread/inject_items', {
        threadId, items: [{ type: 'message', role: 'user', content: [{ type: 'input_text', text: 'retained thread' }] }],
      });
      await native.call('thread/unsubscribe', { threadId });
      assert((await native.call('thread/loaded/list', {})).data.includes(threadId));
      let attempts = 0;
      const session = await codexBackend.open({ kind: 'resume', sessionId: threadId, cwd }, {
        cwd, env, executableOverride: executable, locale: () => 'en', debug() {},
        async sharedCodex(...args) {
          attempts++;
          if (race && attempts === 1) return;
          const result = await sharedCodex(...args);
          assert.equal(result.hub.pid, undefined);
          assert.notEqual(result.hub, native);
          return result;
        },
      }, { env });
      try {
        assert.equal(attempts, race ? 2 : 1);
        assert.equal(session.ref.sessionId, threadId);
        assert.equal(session.status, 'idle');
      } finally {
        await session.dispose();
        release();
      }
    });
}
