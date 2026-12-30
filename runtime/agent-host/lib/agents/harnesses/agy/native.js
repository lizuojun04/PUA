import { basename } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { AgentError } from '../../errors.js';

const run = promisify(execFile);
const conversationId = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;

export function sessionDeletion(file, args) {
  if (args.some(arg => /^--(?:app[-_]data[-_]dir|gemini[-_]dir|cli_dir_name)(?:=|$)/.test(arg))) return;
  return {
    accepts: id => conversationId.test(id),
    async remove(id, env) {
      let output;
      try {
        const { stdout, stderr } = await run(file, ['conversations', 'clean', '--yes', id], { env, timeout: 30000 });
        output = stdout + '\n' + stderr;
      } catch {
        throw new AgentError('delete-failed', 'Antigravity could not delete the conversation. Check its status before retrying.');
      }
      if (!/Deleted 1 conversation\(s\), reclaimed /.test(output)) {
        throw new AgentError('delete-unconfirmed', 'Antigravity did not confirm deletion. Check whether the conversation is still active.');
      }
    },
  };
}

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
