import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, readdir, readFile, symlink, unlink, writeFile } from 'node:fs/promises';
import { request } from 'node:http';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { fileURLToPath } from 'node:url';
import { findHost } from '../instance.js';
import { managedPrefix } from '../agents/managed-prefix.js';

const folder = join(homedir(), '.pua', 'hosts');
const quote = s => "'" + s.replaceAll("'", "'\\''") + "'";
export const ssh = ['-oBatchMode=yes','-oStrictHostKeyChecking=yes','-oServerAliveInterval=15','-oServerAliveCountMax=3','-oConnectTimeout=12'];
export function checkAlias(alias) {
  if (!alias || !/^[a-zA-Z0-9_][\w.-]*$/.test(alias)) throw Error('provide an SSH alias from ~/.ssh/config');
}
async function success(p) {
  const [code] = await once(p, 'exit');
  if (code !== 0) throw Error('SSH or deployment failed (' + code + ')');
}
function remote(alias, script, stdio = 'inherit') {
  checkAlias(alias);
  return spawn('ssh', [...ssh, '-T','--',alias, script], { stdio });
}
async function transfer(alias, root, paths, script, dereference = false) {
  const tar = spawn('tar', [dereference ? '-czhf' : '-czf', '-', '-C', root, ...paths], { stdio:['ignore','pipe','inherit'] });
  const child = remote(alias, 'set -eu; umask 077; cd "$HOME/.pua"; ' + script, ['pipe','inherit','inherit']);
  await Promise.all([success(tar), success(child), pipeline(tar.stdout, child.stdin)]);
}

export async function ensureRemote(alias) {
  const probe = remote(alias, `set -eu; umask 077; mkdir -p "$HOME/.pua"; cd "$HOME/.pua"
if [ -x bin/pua ] && bin/pua status >/dev/null; then echo PUA:running
elif [ -x runtime/bin/node ]; then echo PUA:ready
elif [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then echo PUA:x64
else echo PUA:system; fi`, ['ignore','pipe','inherit']);
  let state = '';
  probe.stdout.on('data', b => state += b);
  await success(probe);
  if (state.includes('PUA:running')) return;
  if (state.includes('PUA:x64') && managedPrefix && process.arch === 'x64') {
    await transfer(alias, managedPrefix, ['bin/node','lib/node_modules/npm','pua-tools'],
      `t=$(mktemp -d runtime.XXXXXXXX); trap 'rm -rf "$t"' EXIT
       tar -xzf - -C "$t"; ln -s ../lib/node_modules/npm/bin/npm-cli.js "$t/bin/npm"
       ln -s ../lib/node_modules/npm/bin/npx-cli.js "$t/bin/npx"
       "$t/bin/node" --version; mv -T "$t" runtime`, true);
  }
  await transfer(alias, fileURLToPath(new URL('../../', import.meta.url)), ['bin','lib','package.json'],
    `t=$(mktemp -d package.XXXXXXXX); trap 'rm -rf "$t"' EXIT
     tar -xzf - -C "$t"
     PATH="$HOME/.pua/runtime/bin:$HOME/.local/bin:$PATH"
     node -e 'if (+process.versions.node.split(".")[0] < 22) process.exit(1)' || { echo "PUA needs Node 22+ in ~/.local/bin or the Linux desktop bundle" >&2; exit 1; }
     node "$t/bin/pua.js" update; bin/pua server start`);
}

async function addHost(alias) {
  await ensureRemote(alias);
  await success(remote(alias, '"$HOME/.pua/bin/pua" console'));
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

// Only the existing restricted Hive protocol crosses this pipe. Tokens stay on their respective hosts.
async function peer() {
  const host = await findHost();
  if (!host) throw Error('PUA server is offline');
  const req = request(new URL('/pua/peer', host.url), { headers: { authorization: 'Bearer '+host.token, connection:'Upgrade', upgrade:'pua-hive' } });
  req.on('response', res => req.destroy(Error('peer connection refused: '+res.statusCode)));
  const upgraded = once(req, 'upgrade');
  req.end();
  const [,socket,head] = await upgraded;
  if (head.length) socket.unshift(head);
  return socket;
}

export async function sshClient([cmd, alias, ...args]) {
  if (cmd === 'console') return consoleSession();
  if (cmd === 'peer') {
    const socket = await peer();
    process.stdin.pipe(socket).pipe(process.stdout);
    socket.once('close', () => process.stdin.destroy());
    return;
  }
  if (cmd === 'host') {
    const action = alias;
    alias = args.shift();
    if (action === 'list') {
      const saved = await readdir(folder).catch(e => { if (e.code !== 'ENOENT') throw e; return []; });
      const config = await readFile(join(homedir(),'.ssh/config'),'utf8').catch(()=>'');
      const names = [...config.matchAll(/^\s*Host\s+([^#\n]+)/gmi)].flatMap(m => m[1].trim().split(/\s+/)).filter(name => !/[!*?]/.test(name));
      for (const name of new Set([...saved,...names])) console.log(saved.includes(name)?'✓':' ',name);
      return;
    }
    checkAlias(alias);
    if (action === 'add') return addHost(alias);
    if (action === 'remove') return unlink(join(folder,alias));
    if (action !== 'link') throw Error('host add|list|link|remove');
    // Explicit consent per link. Disconnecting this process withdraws the route.
    const socket = await peer();
    const sshPeer = remote(alias,'"$HOME/.pua/bin/pua" start >/dev/null && exec "$HOME/.pua/bin/pua" peer',['pipe','pipe','inherit']);
    sshPeer.stdout.pipe(socket).pipe(sshPeer.stdin);
    socket.on('close', () => sshPeer.kill());
    sshPeer.stdin.on('error', () => socket.destroy());
    sshPeer.once('exit', () => socket.destroy());
    return success(sshPeer);
  }
  checkAlias(alias);
  if (cmd === 'connect') await ensureRemote(alias);
  const interactive = cmd === 'connect' || !args.length || ['tui','chat','attach'].includes(args[0]);
  const command = cmd === 'connect' ? '"$HOME/.pua/bin/pua" console && { tmux attach -t "=pua" || "$HOME/.pua/bin/pua" tui; }' : 'exec "$HOME/.pua/bin/pua" ' + args.map(quote).join(' ');
  return success(spawn('ssh',[...ssh,interactive && process.stdin.isTTY ? '-t':'-T','--',alias,command],{stdio:'inherit'}));
}
