import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import * as module from 'node:module';

export function nativeSession() {
  let child, ready = false, next = 0;
  const pending = new Map();
  function sessionLaunch(launch) {
    const { command, cwd, env } = launch;
    const file = command.includes('/') ? resolve(cwd, command) :
      (env.PATH || process.env.PATH).split(':').map(dir => resolve(cwd, dir, command)).find(path => existsSync(path));
    if (!file || !existsSync(file) || !module.registerHooks) return launch;
    const entry = realpathSync(file);
    if (!entry.endsWith('/dist/main.mjs')) return launch;
    const manifest = join(dirname(entry), '..', 'package.json');
    if (!existsSync(manifest)) return launch;
    const { name, version } = JSON.parse(readFileSync(manifest, 'utf8'));
    if (name !== '@moonshot-ai/kimi-code' || !['2.10.1', '2.11.1'].includes(version)) return launch;
    const loader = new URL('./services.js', import.meta.url);
    if (version === '2.10.1') {
      loader.search = 'skills';
      return { ...launch, command: process.execPath, args: ['--import', loader.href, entry, ...launch.args] };
    }
    return { ...launch, command: process.execPath, args: ['--import', loader.href, entry, ...launch.args], ipc(proc) {
      ready = false;
      child = proc;
      proc.on('message', ({ channel, id, error, result }) => {
        if (channel !== 'kimi-control') return;
        if (id === 'ready' && child === proc) ready = true;
        else pending.get(id)?.finish(error, result);
      });
      proc.once('close', () => {
        if (child === proc) ready = false;
        for (const job of pending.values()) if (job.owner === proc) job.finish('Kimi disconnected');
      });
    } };
  }
  function call(sessionId, operation, args) {
    return new Promise((resolve, reject) => {
      const id = ++next;
      function finish(error, result) {
        pending.delete(id);
        if (error) reject(new Error(error));
        else resolve(result);
      }
      pending.set(id, { owner: child, finish });
      child.send({ channel:'kimi-control', id, sessionId, operation, args }, e => e && finish(e.message));
    });
  }
  return { sessionLaunch, bind: id => ready ? call.bind(null, id) : undefined };
}
