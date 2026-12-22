import { AsyncLocalStorage } from 'node:async_hooks';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { glob, mkdir, realpath, readdir, readFile, symlink, unlink, writeFile } from 'node:fs/promises';
import { request } from 'node:http';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { pipeline } from 'node:stream/promises';
import { stripVTControlCharacters } from 'node:util';
import { fileURLToPath } from 'node:url';
import { findHost } from '../instance.js';
import { managedPrefix } from '../agents/managed-prefix.js';
import { cleanAgentDiagnostic } from '../agents/diagnostics.js';

const folder = join(homedir(), '.pua', 'hosts');
export const ssh = ['-oBatchMode=yes','-oStrictHostKeyChecking=yes','-oServerAliveInterval=15','-oServerAliveCountMax=3','-oConnectTimeout=12'];
export function checkAlias(alias) {
  if (typeof alias !== 'string' || !/^[a-zA-Z0-9_][\w.-]*$/.test(alias)) throw Error('provide an SSH alias from ~/.ssh/config');
}
export function diagnostic(child) {
  let tail = '';
  child.stderr.on('data', chunk => { tail = (tail + chunk).slice(-2048); });
  return () => cleanAgentDiagnostic(stripVTControlCharacters(tail)).trim().split(/\r?\n/).at(-1);
}
export async function success(p, name = 'SSH') {
  const reason = p.stderr && diagnostic(p);
  const [code, signal] = await once(p, 'close');
  if (code === 0) return;
  const detail = reason?.() || (code === 255 ? 'Check the SSH connection and host availability.' : '');
  throw Error(`${name} failed (${signal || 'exit ' + code}) ${detail}`.trim());
}
const activeControl = new AsyncLocalStorage();
export const withControl = (path, run) => activeControl.run(path, run);
function options() {
  const path = activeControl.getStore();
  return path ? [...ssh, '-S', path, '-oProxyCommand=false'] : ssh;
}
export function remote(alias, script, stdio = 'inherit', tty = false) {
  checkAlias(alias);
  return spawn('ssh', [...options(), tty ? '-t' : '-T','--',alias, script], { stdio });
}
async function transfer(alias, root, paths, script, step, dereference = false) {
  const tar = spawn('tar', [dereference ? '-czhf' : '-czf', '-', '-C', root, ...paths], { stdio:['ignore','pipe','pipe'] });
  const child = remote(alias, 'set -eu; umask 077; cd "$HOME/.pua"; ' + script, 'pipe');
  createInterface({ input: child.stdout }).on('line', line => {
    if (line === 'PUA:install') step('Install PUA');
    if (line === 'PUA:start') step('Start PUA Host');
  });
  // A dropped SSH session can also break tar's pipe. Preserve the SSH diagnostic.
  const results = await Promise.allSettled([success(child), success(tar, 'tar'), pipeline(tar.stdout, child.stdin)]);
  const failure = results.find(result => result.status === 'rejected');
  if (failure) throw failure.reason;
}

export async function ensureRemote(alias, { client = false, step = () => {} } = {}) {
  step('Check remote PUA Host');
  const probe = remote(alias, `set -eu; umask 077; mkdir -p "$HOME/.pua"; cd "$HOME/.pua"
if [ -x bin/pua ] && current=$(bin/pua status --json); then
  if [ "${client ? 'yes' : 'no'}" = no ] || echo "$current" | grep -q '"client":1'; then echo PUA:running; else echo PUA:upgrade; fi
elif [ -x bin/pua ] && [ "${client ? 'yes' : 'no'}" = no ] && echo "$current" | grep -q '"running":false'; then echo PUA:stopped
elif [ -x runtime/bin/node ]; then echo PUA:ready
elif [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then echo PUA:x64
else echo PUA:system; fi`, ['ignore','pipe','pipe']);
  let state = '';
  probe.stdout.on('data', b => state += b);
  await success(probe);
  if (state.includes('PUA:running')) return;
  if (state.includes('PUA:stopped')) {
    step('Start PUA Host');
    return success(remote(alias, '"$HOME/.pua/bin/pua" server start', ['ignore','ignore','pipe']));
  }
  if (state.includes('PUA:x64') && managedPrefix && process.arch === 'x64') {
    step('Upload and verify Node runtime');
    await transfer(alias, managedPrefix, ['bin/node','lib/node_modules/npm','pua-tools'],
      `t=$(mktemp -d runtime.XXXXXXXX); trap 'rm -rf "$t"' EXIT
       tar -xzf - -C "$t"; ln -s ../lib/node_modules/npm/bin/npm-cli.js "$t/bin/npm"
       ln -s ../lib/node_modules/npm/bin/npx-cli.js "$t/bin/npx"
       "$t/bin/node" --version >/dev/null; mv -T "$t" runtime`, step, true);
  }
  step('Upload PUA package');
  await transfer(alias, fileURLToPath(new URL('../../', import.meta.url)), ['bin','lib','package.json'],
    `t=$(mktemp -d package.XXXXXXXX); trap 'rm -rf "$t"' EXIT
     tar -xzf - -C "$t"
     echo PUA:install
     PATH="$HOME/.pua/runtime/bin:$HOME/.local/bin:$PATH"
     node -e 'if (+process.versions.node.split(".")[0] < 22) process.exit(1)' || { echo "PUA needs Node 22+ in ~/.local/bin or the Linux desktop bundle" >&2; exit 1; }
     node "$t/bin/pua.js" update >/dev/null
     echo PUA:start
     bin/pua server start >/dev/null`, step);
  if (state.includes('PUA:upgrade')) {
    step('Wait for PUA Host upgrade');
    // Installation schedules an idle handover. Never force-stop an active agent.
    const wait = remote(alias, `for n in 1 2 3 4 5; do
      "$HOME/.pua/bin/pua" status --json | grep -q '"client":1' && exit 0
      sleep 1
    done; exit 1`, 'ignore');
    if ((await once(wait, 'exit'))[0]) throw Error('PUA Host upgrade pending. Reconnect after active sessions finish.');
  }
}

export async function hostList() {
  const saved = await readdir(folder).catch(e => { if (e.code !== 'ENOENT') throw e; return []; });
  const names = new Set(saved);
  const visited = new Set();
  const base = join(homedir(), '.ssh');
  async function read(file) {
    const path = await realpath(file).catch(() => null);
    if (!path || visited.has(path)) return;
    visited.add(path);
    const config = await readFile(path, 'utf8').catch(() => '');
    for (const [, directive, rest] of config.matchAll(/^[ \t]*(Host|Include)(?:[ \t]*=[ \t]*|[ \t]+)(.+)$/gmi)) {
      for (const [token, quoted, single, literal] of rest.matchAll(/"([^"]*)"|'([^']*)'|([^\s#]+)|#.*/g)) {
        if (token.startsWith('#')) break;
        const value = quoted ?? single ?? literal;
        if (directive.toLowerCase() === 'host') names.add(value);
        else {
          // Even nested Include paths are relative to ~/.ssh.
          const pattern = value.startsWith('~/') ? join(homedir(), value.slice(2)) : value;
          for await (const entry of glob(pattern, {cwd: base})) await read(entry.startsWith('/') ? entry : join(base, entry));
        }
      }
    }
  }
  await read(join(base, 'config'));
  return [...names].filter(name => /^[a-zA-Z0-9_][\w.-]*$/.test(name)).map(alias => ({alias, saved: saved.includes(alias)}));
}

export const removeHost = alias => unlink(join(folder, alias));

export async function addHost(alias) {
  await success(remote(alias, '"$HOME/.pua/bin/pua" console', ['ignore', 'ignore', 'pipe']));
  await mkdir(folder, {recursive:true, mode:0o700});
  await writeFile(join(folder,alias), alias, {mode:0o600});
}

export async function consoleSession() {
  const bin = join(homedir(),'.pua/bin/pua');
  const local = join(homedir(),'.local/bin');
  await mkdir(local, {recursive:true});
  await symlink(bin, join(local,'pua')).catch(e => { if (e.code !== 'EEXIST') throw e; });
  const tmux = (...args) => once(spawn('tmux',args,{stdio:'ignore'}),'exit').then(([code])=>code);
  try {
    if (await tmux('has-session','-t','=pua') && await tmux('new-session','-d','-s','pua',bin,'tui') && await tmux('has-session','-t','=pua')) throw Error('tmux session creation failed');
  } catch(e) {
    if (e.code !== 'ENOENT') throw e;
    console.error('tmux unavailable. Run ~/.pua/bin/pua tui to attach directly.');
  }
}

// Upgrade to a Hive peer stream or a multiplexed client relay after authenticating to the target Host.
export async function peer(path, host) {
  host ??= await findHost();
  if (!host) throw Error('PUA server is offline');
  const req = request(new URL(path, host.url), { headers: { authorization: 'Bearer '+host.token, connection:'Upgrade', upgrade:'pua-hive' } });
  const upgraded = new Promise((resolve, reject) => {
    req.once('upgrade', (...args) => resolve(args));
    req.once('error', reject);
    req.once('response', res => {
      res.resume();
      reject(Error('Peer connection refused: ' + res.statusCode));
    });
  });
  req.end();
  const [,socket,head] = await upgraded;
  if (head.length) socket.unshift(head);
  return socket;
}
