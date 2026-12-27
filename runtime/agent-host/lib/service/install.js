import { spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { chmod, cp, mkdir, readdir, readFile, rename, rm, stat, writeFile } from 'node:fs/promises';
import { readFileSync, watch } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join, relative } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { callHost, claimInstall, DEFAULT_DATA_ROOT, findHost } from '../instance.js';
import { readAutostart, refreshAutostart, setAutostart } from './autostart.js';

const PACKAGE = fileURLToPath(new URL('../../', import.meta.url));
const PARTS = ['bin', 'lib', 'package.json'];
export const PROGRAM_ROOT = process.env.PUA_HOST_HOME?.trim() || join(homedir(), '.pua', 'host');
const launcher = join(dirname(PROGRAM_ROOT), 'bin', 'pua');
const stateFile = join(PROGRAM_ROOT, 'state.json');
const versions = join(PROGRAM_ROOT, 'versions');
export const RUNNER = join(PROGRAM_ROOT, 'run.mjs');

const icon = 'lib/notifications/pua.png';
export function notificationLogo() {
  // A busy Host and attached terminals can outlive multiple client updates.
  if (!PACKAGE.startsWith(versions + '/')) return join(PACKAGE, icon);
  const { current } = JSON.parse(readFileSync(stateFile, 'utf8'));
  return join(versions, current.hash, icon);
}

export async function readInstalled() {
  try { return JSON.parse(await readFile(stateFile, 'utf8')); } catch { return undefined; }
}

export async function contentHash(root = PACKAGE) {
  return (await packageBuilds(root)).build;
}

export async function packageBuilds(root = PACKAGE) {
  const listed = await Promise.all(PARTS.map(async part => {
    const full = join(root, part);
    if (part.includes('.')) return [full];
    const entries = await readdir(full, { recursive: true, withFileTypes: true });
    return entries.filter(entry => entry.isFile()).map(entry => join(entry.parentPath, entry.name));
  }));
  const files = listed.flat();
  const named = files.map(file => [relative(root, file).replaceAll('\\', '/'), file]).sort(([a], [b]) => (a < b ? -1 : 1));
  const contents = await Promise.all(named.map(([, file]) => readFile(file)));
  const hash = createHash('sha256');
  const host = createHash('sha256');
  for (let i = 0; i < named.length; i++) {
    const [name] = named[i];
    const bytes = contents[i];
    const header = `${name}\0${bytes.length}\0`;
    hash.update(header).update(bytes);
    if (name !== icon && name !== 'lib/cli.js' && !name.startsWith('lib/tui/')) host.update(header).update(bytes);
  }
  return { build: hash.digest('hex').slice(0, 16), hostBuild: host.digest('hex').slice(0, 16) };
}

export const SERVICE_PATH = '/pua/v1/agent-host';
const ask = (running, action) => callHost(running, SERVICE_PATH, { method: 'POST', body: JSON.stringify({ action }) });

async function replace(file, text) {
  const next = `${file}.${randomUUID()}`;
  await writeFile(next, text, { mode: 0o600 });
  await rename(next, file);
}

function absent(failure) {
  if (failure.code === 'ENOENT') return false;
  throw failure;
}

export async function install({ id, dataRoot }) {
  // Verify the server module graph before publishing a new version.
  await import('../server.js');
  await mkdir(versions, { recursive: true, mode: 0o700 });
  const release = await claimInstall(join(PROGRAM_ROOT, 'install.lock'));
  try { return await publish(id, dataRoot); }
  finally { await release(); }
}

async function publish(id, dataRoot) {
  const { build: hash, hostBuild } = await packageBuilds();
  const state = await readInstalled(), target = join(versions, hash);
  const present = name => stat(join(target, name)).then(info => info.isFile(), absent);
  if (!await present('bin/pua.js') || !await present('lib/server.js') || !await present('package.json')) {
    const copy = join(versions, `.${randomUUID()}`);
    try {
      for (const part of PARTS) await cp(join(PACKAGE, part), join(copy, part), { recursive: true });
      await rm(target, { recursive: true, force: true });
      await rename(copy, target);
    } finally { await rm(copy, { recursive: true, force: true }); }
  }
  const previous = state?.current.hash === hash ? state.previous : state?.current;
  const runner = await readFile(new URL('./run.mjs', import.meta.url), 'utf8');
  if (await readFile(RUNNER, 'utf8').catch(absent) !== runner) await replace(RUNNER, runner);
  await replace(stateFile, JSON.stringify({ current: { id, hash, hostBuild }, ...(previous ? { previous } : {}) }));
  const quote = value => "'" + value.replaceAll("'", "'\\''") + "'";
  await mkdir(dirname(launcher), { recursive: true, mode: 0o700 });
  const loader = "const h=process.argv[1],v=require(h+'/state.json').current.hash;process.argv[1]=h+'/versions/'+v+'/bin/pua.js';import(require('node:url').pathToFileURL(process.argv[1]))";
  await replace(launcher, `#!/bin/sh\nexec ${quote(process.execPath)} -e ${quote(loader)} -- ${quote(PROGRAM_ROOT)} "$@"\n`);
  await chmod(launcher, 0o700);
  await refreshAutostart(RUNNER).catch(() => {});
  const running = await findHost(dataRoot);
  if (running?.build && running.hostBuild !== hostBuild) await ask(running, 'restart-idle');
  const kept = new Set([hash, previous?.hash, running?.build]);
  for (const name of await readdir(versions)) if (/^[0-9a-f]{16}$/.test(name) && !kept.has(name)) await rm(join(versions, name), { recursive: true, force: true }).catch(() => {});
  for (const name of await readdir(dirname(PROGRAM_ROOT))) {
    if (!/^incoming-[0-9a-f]{1,16}(\.tgz)?$/.test(name)) continue;
    const path = join(dirname(PROGRAM_ROOT), name);
    const own = name.replace('.tgz', '') === basename(PACKAGE);
    if (own || Date.now() - (await stat(path)).mtimeMs > 3600_000) await rm(path, { recursive: true, force: true }).catch(() => {});
  }
  return { id, hash };
}

export async function start(dataRoot = DEFAULT_DATA_ROOT, args = []) {
  let running = await findHost(dataRoot);
  if (running) return running;
  await refreshAutostart(RUNNER).catch(() => {});
  const child = spawn(process.execPath, [RUNNER, ...args], { detached: true, stdio: 'ignore', cwd: homedir() });
  let ended;
  child.once('error', failure => { ended = failure.message; });
  child.once('exit', () => { ended ??= 'it ended at once'; });
  child.unref();
  // The daemon publishes host.json atomically once it starts listening.
  // Keep polling as a fallback on filesystems without watch support.
  await mkdir(dataRoot, { recursive: true });
  let watcher, wake;
  try {
    try {
      watcher = watch(dataRoot, (_, name) => { if (name === 'host.json') wake?.(); });
      watcher.on('error', () => watcher.close());
    } catch { /* Poll below. */ }
    const until = Date.now() + 45_000;
    while (!(running = await findHost(dataRoot))) {
      if (ended || Date.now() >= until) {
        const log = (await readFile(join(PROGRAM_ROOT, 'last-run.log'), 'utf8').catch(() => '')).trim().split('\n').slice(-5).join('\n');
        throw new Error(`the agent host did not start: ${log || ended || 'no answer'}`);
      }
      await new Promise(resolve => {
        const timer = setTimeout(resolve, 100);
        wake = () => { clearTimeout(timer); resolve(); };
      });
    }
    return running;
  } finally { watcher?.close(); }
}

export async function stop(dataRoot) {
  if (await readInstalled()) await writeFile(join(PROGRAM_ROOT, 'stop'), '');
  const running = await findHost(dataRoot);
  if (!running) return false;
  const response = await ask(running, 'stop');
  if (!response.ok) {
    await rm(join(PROGRAM_ROOT, 'stop'), { force: true });
    const failure = await response.json();
    throw Object.assign(Error(failure.error.message), { code: failure.error.code });
  }
  for (const until = Date.now() + 30_000; ; await delay(100)) {
    try { process.kill(running.pid, 0); } catch { return true; }
    if (Date.now() > until) throw new Error(`the agent host is still closing (pid ${running.pid})`);
  }
}

export async function uninstall(dataRoot) {
  await stop(dataRoot);
  if ((await readAutostart()).on) await setAutostart(false, RUNNER);
  await rm(launcher, { force: true });
  await rm(PROGRAM_ROOT, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
}
