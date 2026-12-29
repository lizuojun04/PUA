import { createConnection } from 'node:net';
import { realpath } from 'node:fs/promises';
import { join } from 'node:path';

export async function daemonSettings(settings, home) {
  const path = await realpath(join(home, 'app-server-control/app-server-control.sock'));
  return {
    ...settings,
    args: ['app-server', 'proxy', '--sock', path],
    daemonTransport: (WebSocket, maxPayload) => ({ onLine, onExit }) => {
      const ws = new WebSocket('ws://localhost/', {
        createConnection: () => createConnection(path), perMessageDeflate: false, maxPayload,
      });
      const pending = [];
      let failure;
      ws.on('open', () => {
        for (const line of pending) ws.send(line);
        pending.length = 0;
      });
      ws.on('message', bytes => onLine(bytes.toString('utf8')));
      ws.on('error', error => { failure = error; });
      ws.on('close', () => onExit({ code: null, signal: null, error: failure }));
      return {
        write(line) {
          if (ws.readyState === WebSocket.CONNECTING) pending.push(line);
          else if (ws.readyState === WebSocket.OPEN) ws.send(line);
        },
        async close() { ws.terminate(); },
      };
    },
  };
}
