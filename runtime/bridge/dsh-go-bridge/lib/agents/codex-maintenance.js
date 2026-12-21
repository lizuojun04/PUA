import { execFile } from 'node:child_process';
import { existsSync, realpathSync } from 'node:fs';
import { readdir, readFile, readlink, stat } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, join } from 'node:path';
import { promisify } from 'node:util';
import { AgentError } from './errors.js';

const run = promisify(execFile);
const busy = reason => new AgentError('agent-busy', reason);
export const daemonCommand = async (file, env, args, signal) => {
  try {
    const { stdout } = await run(file, ['app-server', 'daemon', ...args], {
      env, cwd: homedir(), signal, timeout: 90_000, windowsHide: true,
    });
    return stdout;
  } catch {
    throw new AgentError('daemon-failed', 'Codex daemon ' + args[0] + ' failed. Check the daemon on the host.');
  }
};

// Inspect only processes belonging to this installation. A CLI in another tmux
// pane can be using a private app-server which the native daemon cannot list.
async function checkClients(file, module) {
  if (process.platform !== 'linux') return;
  const own = new Set(module.codexHubPids?.());
  const exe = realpathSync(file);
  const root = exe.includes('/packages/standalone/releases/') ? exe.split('/releases/')[0] + '/releases/'
    : exe.endsWith('/@openai/codex/bin/codex.js') ? exe.slice(0, -'codex/bin/codex.js'.length) : null;
  for (const pid of await readdir('/proc')) {
    if (!/^\d+$/.test(pid) || own.has(Number(pid))) continue;
    const dir = '/proc/' + pid;
    try {
      if ((await readFile(dir + '/comm', 'utf8')).trim() !== 'codex' || (await stat(dir)).uid !== process.getuid()) continue;
      const path = (await readlink(dir + '/exe')).replace(/ \(deleted\)$/, '');
      if (path !== exe && !(root && path.startsWith(root))) continue;
      const args = (await readFile(dir + '/cmdline', 'utf8')).split('\0');
      if (args.includes('--managed-daemon') || args.includes('--version')) continue;
      throw busy('Close the separate Codex client on this host before maintenance.');
    } catch (error) {
      if (error.code === 'ENOENT' || error.code === 'ESRCH') continue;
      if (error instanceof AgentError) throw error;
      if (error.code === 'EACCES' && (await stat(dir).catch(() => null))?.uid !== process.getuid()) continue;
      throw busy('Cannot verify whether another Codex client is working.');
    }
  }
}

async function checkThreads(file, env, module) {
  const hub = module.acquireCodexHub({
    executable: file, args: ['app-server', 'proxy'], env, cwd: homedir(), credentialMode: 'codex',
  }, { handshakeTimeoutMs: 5000, restartDelaysMs: [] });
  const release = hub.retain();
  try {
    await hub.ready;
    const call = (method, params) => hub.call(method, params, { timeoutMs: 5000 });
    let cursor;
    do {
      const page = await call('thread/loaded/list', { cursor });
      for (const threadId of page.data) {
        const { thread } = await call('thread/read', { threadId, includeTurns: false });
        if (!['idle', 'notLoaded'].includes(thread?.status?.type))
          throw busy('Finish the active Codex daemon session before maintenance.');
      }
      cursor = page.nextCursor;
    } while (cursor);
  } catch (error) {
    if (error instanceof AgentError) throw error;
    throw busy('Cannot verify Codex daemon sessions. Check the daemon on this host.');
  } finally {
    release();
  }
}

export async function inspectCodex(file, env, module, signal) {
  if (!file || ['node', 'node.exe'].includes(basename(file))) return;
  const home = env.CODEX_HOME || join(homedir(), '.codex');
  const socket = join(home, 'app-server-control', 'app-server-control.sock');
  const installed = join(home, 'packages', 'app-server-daemon', 'current', 'bin', basename(file));
  await checkClients(file, module ?? {});
  if (!existsSync(socket) && !existsSync(installed)) return;
  module ??= await import('../vendor/agent-backends/agent-backends.mjs');
  const versions = async () => JSON.parse(await daemonCommand(file, env, ['version'], signal));
  const running = existsSync(socket);
  if (running) await checkThreads(file, env, module);
  return async function synchronize({ login, reload, progress }) {
    if (login && !running) return;
    await checkClients(file, module);
    const execute = (...args) => daemonCommand(file, env, args, signal);
    if (running) {
      await checkThreads(file, env, module);
      await module.closeAllCodexHubs();
    }
    progress?.({ stage: 'synchronizing', text: 'Synchronizing Codex daemon' });
    const before = running && await versions();
    if (!before || before.cliVersion !== before.managedCodexVersion)
      await execute('update', '--from-cli', '--yes');
    else if (login || reload || before.appServerVersion !== before.cliVersion) await execute('restart');
    if (!running && !existsSync(socket)) return;
    const after = await versions();
    if (after.status !== 'running' || !after.cliVersion || after.cliVersion !== after.managedCodexVersion ||
        after.cliVersion !== after.appServerVersion)
      throw new AgentError('daemon-mismatch', 'Codex daemon did not synchronize with the CLI.');
  };
}
