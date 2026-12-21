import { execFile, spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { chmod, mkdir, rm } from 'node:fs/promises';
import { connect, createServer } from 'node:net';
import { basename, join } from 'node:path';
import { promisify } from 'node:util';
import { AgentError } from './errors.js';

const run = promisify(execFile);
function agyEnv(base) {
  const env = { ...base, AGY_ENABLE_SHARED_SERVER: '1' };
  delete env.GEMINI_API_KEY;
  delete env.GOOGLE_GEMINI_BASE_URL;
  return env;
}

async function agyStatus(file, env) {
  const { stdout } = await run(file, ['server', 'status'], { env, timeout: 5000 });
  return stdout;
}

export async function inspectAgy(file, base) {
  if (!file || basename(file) !== 'agy') return;
  const env = agyEnv(base);
  // Older CLI builds have no server subcommand.
  const status = await agyStatus(file, env).catch(() => '');
  if (!/^Status:\s+running/m.test(status)) return;
  if (!/^Active turns:\s+0\s*$/m.test(status))
    throw new AgentError('agent-busy', 'Finish the active Antigravity server tasks first.');
  return async function synchronize({ progress }) {
    progress?.({ stage: 'synchronizing', text: 'Synchronizing Antigravity server' });
    try {
      await run(file, ['server', 'restart', '--wait'], { env, timeout: 90000 });
    } catch {
      throw new AgentError('daemon-failed', 'Check the Antigravity server on the host.');
    }
  };
}

const socketPath = root => join(root, 'native', 'opencode.sock');

// OpenCode's ACP process can also serve native "attach". Give the native
// client the ephemeral password only over a per-user socket, never argv/disk.
export async function openCodeListener(root) {
  const dir = join(root, 'native');
  await mkdir(dir, { recursive: true, mode: 0o700 });
  await chmod(dir, 0o700);
  const path = socketPath(root);
  await rm(path, { force: true });
  const probe = createServer();
  probe.listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  const password = randomBytes(32).toString('base64url');
  const authorization = 'Basic ' + Buffer.from('opencode:' + password).toString('base64');
  const url = 'http://127.0.0.1:' + port;
  const server = createServer(async socket => {
    socket.on('error', () => {});
    // Fail closed if an older CLI ignores the listener flags.
    try {
      const response = await fetch(url + '/session', { signal: AbortSignal.timeout(3000), redirect: 'error' });
      await response.body?.cancel();
      if (response.status === 401) return socket.end(JSON.stringify({ port, password }));
    } catch { /* The server may still be starting. */ }
    socket.end();
  });
  server.listen(path);
  await once(server, 'listening');
  return {
    launch(launch) {
      return {
        ...launch, args: ['acp', '--hostname', '127.0.0.1', '--port', String(port)],
        env: { ...launch.env, OPENCODE_SERVER_USERNAME: 'opencode', OPENCODE_SERVER_PASSWORD: password },
      };
    },
    async idle() {
      try {
        const res = await fetch(url + '/session/status', {
          headers: { authorization }, signal: AbortSignal.timeout(3000), redirect: 'error',
        });
        return res.ok && Object.values(await res.json()).every(status => status.type === 'idle');
      } catch { return false; }
    },
    close() { server.close(); },
  };
}

export async function nativeAgent(root, [name, session, ...rest]) {
  if (!['codex', 'agy', 'opencode'].includes(name) || rest.length || session?.startsWith('-'))
    throw new Error('Usage: pua native codex|agy|opencode [SESSION]');
  let env = { ...process.env };
  let args;
  if (name === 'opencode') {
    let data = '';
    try {
      const socket = connect(socketPath(root));
      for await (const chunk of socket) data += chunk;
    } catch { throw new Error('Open an official OpenCode chat in PUA on this host first.'); }
    if (!data) throw new Error('The native OpenCode server is not ready.');
    const { port, password } = JSON.parse(data);
    env.OPENCODE_SERVER_USERNAME = 'opencode';
    env.OPENCODE_SERVER_PASSWORD = password;
    args = ['attach', 'http://127.0.0.1:' + port, ...session ? ['--session', session] : []];
  } else if (name === 'agy') {
    env = agyEnv(env);
    const status = await agyStatus(name, env);
    if (/^Status:\s+inactive/m.test(status)) {
      try { await run(name, ['server', 'start'], { env, timeout: 30000 }); }
      catch { throw new Error('Run agy to sign in on this host, then check agy server start.'); }
    }
    args = ['--server', ...session ? ['--conversation', session] : []];
  } else {
    args = ['--remote', 'unix://', ...session ? ['resume', session] : []];
  }
  const child = spawn(name, args, { env, stdio: 'inherit' });
  const [code] = await once(child, 'exit');
  process.exitCode = code ?? 1;
}
