import { routeKey } from './network.js';
import { existsSync } from 'node:fs';
import { readdir, readFile, readlink, realpath } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, dirname, isAbsolute, join } from 'node:path';
import { daemonCommand } from './codex-maintenance.js';

export function daemonOptions(args = []) {
  const options = {};
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '-s' || arg === '--sandbox') options.sandbox = args[++i];
    else if (arg.startsWith('--sandbox=')) options.sandbox = arg.slice(10);
    else if (arg === '-c' || arg === '--config') {
      const match = /^(sandbox_mode|sqlite_home)=(.+)$/.exec(args[++i]);
      if (!match) return;
      let value;
      try { value = JSON.parse(match[2]); } catch { return; }
      if (typeof value !== 'string') return;
      if (match[1] === 'sqlite_home') {
        if (!isAbsolute(value)) return;
        options.sqlite = value;
      } else options.sandbox = value;
    } else return;
  }
  if (options.sandbox && !['danger-full-access', 'workspace-write', 'read-only'].includes(options.sandbox)) return;
  return options;
}

export function daemonEnv(env, args) {
  const sqlite = daemonOptions(args)?.sqlite;
  return sqlite ? { ...env, CODEX_SQLITE_HOME: sqlite } : env;
}

async function matchesSqlite(home, config, requested) {
  if (!requested) return true;
  const wanted = await realpath(requested);
  if (process.platform !== 'linux') return wanted === await realpath(config.sqlite_home || home);
  const { pid } = JSON.parse(await readFile(join(home, 'app-server-daemon/daemon.pid'), 'utf8'));
  const dir = '/proc/' + pid + '/fd';
  for (const name of await readdir(dir)) {
    const path = await readlink(join(dir, name)).catch(() => '');
    if (/\/(state|logs)_\d+\.sqlite$/.test(path)) return dirname(path) === wanted;
  }
  return false;
}

export async function daemonRouteMatches(home, env) {
  if (process.platform !== 'linux') return false;
  const { pid } = JSON.parse(await readFile(join(home, 'app-server-daemon/daemon.pid'), 'utf8'));
  if (!Number.isSafeInteger(pid) || pid <= 0) return false;
  const dir = '/proc/' + pid;
  const command = (await readFile(join(dir, 'cmdline'), 'utf8')).split('\0');
  if (basename(command[0]) !== 'codex' || command[1] !== 'app-server') return false;
  const actual = {};
  for (const item of (await readFile(join(dir, 'environ'), 'utf8')).split('\0')) {
    if (/^(http|https|all|no)_proxy=/i.test(item)) actual[item.slice(0, item.indexOf('='))] = item.slice(item.indexOf('=') + 1);
  }
  return routeKey(actual) === routeKey(env);
}

export async function sharedCodex(settings, args, connect, official, debug) {
  const options = daemonOptions(args);
  if (!options || settings.credentialMode !== 'codex' || process.platform === 'win32') return;
  const { executable, cwd } = settings;
  if (basename(executable) !== 'codex' || settings.env.OPENAI_API_KEY || settings.env.CODEX_API_KEY ||
      !official({})) return;
  const env = daemonEnv(settings.env, args);
  const home = env.CODEX_HOME || join(homedir(), '.codex');
  let release;
  try {
    if (!existsSync(join(home, 'app-server-control/app-server-control.sock'))) {
      await daemonCommand(executable, env, ['start'], AbortSignal.timeout(15000));
    }
    if (!await daemonRouteMatches(home, env)) {
      debug('codex: shared server network differs; using private app-server');
      return;
    }
    const hub = connect({ ...settings, env, args: ['app-server', 'proxy'] });
    release = hub.retain();
    await hub.ready;
    const { config } = await hub.call('config/read', { includeLayers: false, cwd }, { timeoutMs: 5000 });
    if (!official(config) || !await matchesSqlite(home, config, env.CODEX_SQLITE_HOME)) {
      debug('codex: shared server has a different provider or SQLite home; using private app-server');
      return;
    }
    const result = { hub, release, sandbox: options.sandbox };
    release = undefined;
    return result;
  } catch {
    debug('codex: local daemon unavailable; using private app-server');
  } finally { release?.(); }
}
