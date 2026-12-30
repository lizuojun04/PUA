import { randomUUID } from 'node:crypto';
import { readFileSync, realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { AgentError } from '../../errors.js';

function serverEntry(file, args, env) {
  if (env.ZCODE_ACP_RUNTIME?.trim().toLowerCase() === 'bun' || env.ZCODE_ACP_COMPILE === '1') return;
  const flag = args.findIndex(arg => arg === '--backend' || arg.startsWith('--backend='));
  const selected = args[flag] === '--backend' ? args[flag + 1] : args[flag]?.slice('--backend='.length);
  const backend = selected?.trim() || env.ZCODE_ACP_BACKEND?.trim();
  if (backend && backend !== 'zcode') return;
  try {
    const entry = realpathSync(file);
    if (!entry.endsWith('/dist/cli.js')) return;
    const pkg = JSON.parse(readFileSync(join(dirname(entry), '..', 'package.json'), 'utf8'));
    if (pkg.name === 'zcode-acp-server' && pkg.version === '0.118.3') return entry;
  } catch { return; }
}

export function sessionDeletion(file, args, env) {
  if (!serverEntry(file, args, env)) return;
  return {
    offlineOnly: true,
    accepts: id => !!id,
    async remove(id, env, catalog) {
      return catalog.inspect(async (init, request, service) => {
        if (init.agentInfo?.name !== 'zcode-acp-server' || !service?.remove)
          throw new AgentError('unsupported', 'This ZCode server cannot delete sessions.');
        const pending = init.agentCapabilities?._meta?.zcode?.pendingBackgroundWork;
        if (pending === '_zcode/pendingBackgroundWork' && (await request(pending, {})).count)
          throw new AgentError('session-active', 'Stop ZCode background tasks first.');
        return service.remove(id, true);
      }, prepareSession);
    },
  };
}

export function prepareSession(launch) {
  const entry = serverEntry(launch.command, launch.args, launch.env);
  if (!entry) return;
  let child;
  const preload = new URL('./delete-service.js', import.meta.url).href;
  return {
    launch: {
      ...launch, command: process.execPath, args: ['--import', preload, entry, ...launch.args],
      env: { ...launch.env, ZCODE_ACP_RUNTIME: 'node' },
      ipc(proc) { child = proc; },
    },
    service: {
      remove(sessionId, saved = false) {
        if (!child.connected) throw new AgentError('unavailable', 'ZCode is disconnected.');
        const id = randomUUID();
        return new Promise((resolve, reject) => {
          function finish(error, warning) {
            clearTimeout(timer);
            child.off('message', receive);
            child.off('close', disconnected);
            if (error) reject(error);
            else resolve(warning);
          }
          function disconnected() {
            finish(new AgentError('delete-unconfirmed', 'ZCode did not confirm deletion. Refresh the session list.'));
          }
          function receive(reply) {
            if (reply.channel !== 'pua-delete' || reply.id !== id) return;
            if (reply.deleted === sessionId) finish(null, reply.warning);
            else finish(new AgentError('delete-failed', reply.error || 'ZCode refused deletion.'));
          }
          const timer = setTimeout(disconnected, 45000);
          child.on('message', receive);
          child.once('close', disconnected);
          child.send({ channel: 'pua-delete', id, sessionId, saved }, error => { if (error) disconnected(); });
        });
      },
    },
  };
}
