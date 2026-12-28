import { basename } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { AgentError } from '../../errors.js';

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

export async function native({ name, session, root, env }) {
  let args;
  env = agyEnv(env);
  const status = await agyStatus(name, env);
  if (/^Status:\s+inactive/m.test(status)) {
    try { await run(name, ['server', 'start'], { env, timeout: 30000 }); }
    catch { throw new Error('Run agy to sign in on this host, then check agy server start.'); }
  }
  args = ['--server', ...session ? ['--conversation', session] : []];

  return { args, env };
}
