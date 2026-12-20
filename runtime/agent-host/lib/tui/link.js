import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { checkAlias, ensureRemote, ssh } from '../service/ssh.js';
import { peer, remotePeer } from './peer.js';

export async function connect(alias) {
  const requests = new Map();
  let next = 0,
    child,
    write,
    failure;
  function result({ id, frame, error, value }) {
    const pending = requests.get(id);
    if (!pending) return;
    if (frame) return pending.onFrame(frame);
    requests.delete(id);
    if (error) pending.reject(Error(error));
    else pending.resolve(value);
  }
  function end(e) {
    failure = e;
    for (const p of requests.values()) p.reject(e);
    requests.clear();
    child?.stdin.end();
  }
  if (alias) {
    checkAlias(alias);
    await ensureRemote(alias);
    // Keep the relay version tied to this TUI, even if an older host is busy.
    const script = (peer.toString() + '\n(' + remotePeer.toString() + ')()').replaceAll("'", "'\\''");
    child = spawn('ssh', [
      ...ssh,
      '-T',
      '--',
      alias,
      'PATH="$HOME/.pua/runtime/bin:$HOME/.local/bin:$PATH"; exec node -e ' + "'" + script + "'",
    ]);
    let diagnostic = '';
    child.stderr.on('data', (b) => (diagnostic += b));
    child.on('error', end);
    child.stdin.on('error', end);
    child.on('close', () => end(Error(diagnostic.trim() || 'SSH disconnected')));
    createInterface({ input: child.stdout }).on('line', (line) => {
      let packet;
      try {
        packet = JSON.parse(line);
      } catch {
        return;
      } // site login banner
      result(packet);
    });
    write = (data) => child.stdin.write(JSON.stringify(data) + '\n');
  } else write = await peer(result);
  const call = (message, onFrame) =>
    new Promise((resolve, reject) => {
      if (failure) return reject(failure);
      requests.set(++next, { resolve, reject, onFrame });
      write({ id: next, message });
    });
  const info = await call({ op: 'info' });
  return {
    alias,
    info,
    call,
    get closed() {
      return !!failure;
    },
    close() {
      if (!child) void call({ op: 'disconnect' });
      else child.stdin.end();
    },
  };
}
