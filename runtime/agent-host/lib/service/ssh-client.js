import { once } from 'node:events';
import { request } from 'node:http';
import { createInterface } from 'node:readline';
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
    const lease = request(new URL('/pua/connections', host.url), {
      method: 'POST', headers: { authorization: 'Bearer ' + host.token },
    });
    const response = once(lease, 'response');
    lease.end(JSON.stringify({ kind: 'ssh', alias, foreground: cmd === 'host' }));
    try {
      const [res] = await response;
      res.setEncoding('utf8');
      if (cmd === 'host') {
        let connected = false;
        for await (const line of createInterface({ input: res })) {
          const message = JSON.parse(line);
          if (message.step) step(message.step);
          if (message.connected) {
            connected = true;
            finish();
            console.error(`Hive connected to ${alias} · Ctrl+C to disconnect`);
          }
          if (message.error) {
            const detail = message.error.message || message.error;
            throw Error(connected ? `Hive link to ${alias} disconnected. ${detail} Run pua host link ${alias} to reconnect.` : detail);
          }
        }
        throw Error('SSH disconnected');
      }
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
        finish();
        return execute(argv);
      });
    } finally { lease.destroy(); }
  });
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
