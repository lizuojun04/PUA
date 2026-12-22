import { once } from 'node:events';
import { request } from 'node:http';
import { StringDecoder } from 'node:string_decoder';
import { isHiveGreeting } from '../gateway/gateway.js';
import { findHost } from '../instance.js';
import { deployment } from './deploy-progress.js';
import { checkAlias, consoleSession, ensureRemote, peer, remote, success, withControl } from './ssh.js';

export async function sshClient(argv) {
  const [cmd, action] = argv;
  const alias = cmd === 'host' ? argv[2] : ['--host','connect'].includes(cmd) && action;
  if (!alias) return execute(argv);
  checkAlias(alias);
  return deployment(alias, async (step, finish) => {
    step('Connect SSH');
    const host = await findHost();
    if (!host) throw Error('PUA Host is offline');
    // The lease stays open (and silent) for the entire link. A fetch body
    // timeout would tear down the shared SSH master while Hive is still live.
    const lease = request(new URL('/pua/connections', host.url), {
      method: 'POST', headers: { authorization: 'Bearer ' + host.token },
    });
    const response = once(lease, 'response');
    lease.end(JSON.stringify({ kind: 'ssh', alias }));
    try {
      const [res] = await response;
      res.setEncoding('utf8');
      let data = '';
      for await (const part of res.iterator({ destroyOnReturn: false })) {
        data += part;
        if (data.includes('\n')) break;
      }
      if (!data) throw Error('SSH disconnected');
      const address = JSON.parse(data);
      if (address.error) throw Error(address.error.message);
      return await withControl(address.controlPath, async () => {
        await ensureRemote(alias, { step });
        if (cmd === 'host') {
          step('Handshake with Hive');
          return foregroundLink(alias, host, finish);
        }
        finish();
        return execute(argv);
      });
    } finally { lease.destroy(); }
  });
}

async function foregroundLink(alias, host, finish) {
  const socket = await peer('/pua/peer', host);
  const child = remote(alias, 'exec "$HOME/.pua/bin/pua" peer', 'pipe');
  let connected = false, failure;
  const fail = error => {
    failure ??= error;
    child.kill();
  };
  const timeout = setTimeout(() => fail(Error('Hive handshake timed out')), 20000);
  const ready = () => {
    clearTimeout(timeout);
    connected = true;
    finish();
    console.error(`Hive connected to ${alias} · Ctrl+C to disconnect`);
  };
  socket.on('error', fail);
  socket.once('close', () => child.kill());
  child.stdin.on('error', () => socket.destroy());
  child.stdout.on('error', fail);
  observeHandshake(socket, child.stdout, ready, fail);
  child.stdout.pipe(socket).pipe(child.stdin);
  try {
    await success(child);
  } catch (error) {
    failure ??= error;
  } finally {
    clearTimeout(timeout);
    socket.destroy();
  }
  if (!connected) throw failure || Error('Peer closed before the Hive handshake');
  throw Error(`Hive link to ${alias} disconnected. ${failure?.message || 'Peer closed the connection.'} Run pua host link ${alias} to reconnect.`);
}

// Observe just the two greetings. pipe() must receive the full, unmodified
// stream, including any data sent in the same packet as the greeting.
function observeHandshake(local, remote, ready, fail) {
  let first;
  for (const stream of [local, remote]) {
    const decoder = new StringDecoder('utf8');
    let buffer = '';
    function read(chunk) {
      buffer += decoder.write(chunk);
      const end = buffer.indexOf('\n');
      if (end < 0 && buffer.length < 1024) return;
      stream.off('data', read);
      let greeting;
      try { if (end >= 0) greeting = JSON.parse(buffer.slice(0, end)); } catch {}
      if (!isHiveGreeting(greeting)) return fail(Error('Invalid Hive greeting'));
      if (first === greeting.node) return fail(Error('Cannot link this Host to itself'));
      if (first) ready();
      first = greeting.node;
    }
    stream.on('data', read);
  }
}

async function execute([cmd, alias, ...args]) {
  if (cmd === 'console') return consoleSession();
  if (cmd === 'peer' || cmd === 'relay') {
    const socket = await peer('/pua/' + cmd);
    socket.on('error', () => process.stdin.destroy());
    process.stdin.pipe(socket).pipe(process.stdout);
    socket.once('close', () => process.stdin.destroy());
    return;
  }
  checkAlias(alias);
  const interactive = cmd === 'connect' || !args.length || ['tui','chat','attach'].includes(args[0]);
  const quote = s => "'" + s.replaceAll("'", "'\\''") + "'";
  const command = cmd === 'connect' ? '"$HOME/.pua/bin/pua" console && { tmux attach -t "=pua" || "$HOME/.pua/bin/pua" tui; }' : 'exec "$HOME/.pua/bin/pua" ' + args.map(quote).join(' ');
  return success(remote(alias, command, 'inherit', interactive && process.stdin.isTTY));
}
