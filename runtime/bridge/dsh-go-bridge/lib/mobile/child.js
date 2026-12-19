// Only the forked DSH has this channel. A session receives a scoped MCP
// transport, never the application owner's control connection.
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import { officialConnectors } from './official.js';
import { mountDshPeer } from '../agents/dsh-peer.js';
import { mcpEntries } from '../agents/mcp-access.js';

export function mountMobileChild(ctx, skips) {
  const official = officialConnectors(ctx), requests = new Map();
  const clients = new Map(), calls = new Map();
  let enabled = false, phone;
  function releasePhone() { phone?.dispose(); phone = undefined; }
  const send = payload => { if (process.connected) process.send(payload); };
  const events = ['alive','started','took','said','doing','planned','ended','rested','gone','asking'];
  const peers = {
    knows: () => enabled,
    call(key, tool, args, signal) {
      if (!enabled) throw new Error('delegation-disabled');
      const id = randomUUID();
      return new Promise((resolve, reject) => {
        const abort = () => {
          calls.delete(id);
          send({ op: 'cancel', id });
          reject(new Error('cancelled'));
        };
        if (signal?.aborted) return abort();
        signal?.addEventListener('abort', abort, { once: true });
        calls.set(id, ({ result, error }) => {
          signal?.removeEventListener('abort', abort);
          calls.delete(id);
          if (error) reject(new Error(error));
          else resolve(result);
        });
        send({ op: 'call', id, key, tool, args, sessions: driver.sessions() });
      });
    },
  };
  const dsh = mountDshPeer(ctx, { getPeers: () => peers, wanted: () => enabled, skips });
  const { driver } = dsh;
  for (const name of events) peers[name] = (...args) => {
    if (enabled) send({ op: 'event', name, args, sessions: driver.sessions() });
  };
  const release = () => { for (const dispose of clients.values()) dispose(); clients.clear(); };
  async function dispatch(msg) {
    switch (msg.op) {
      case 'activity': {
        const sessions = driver.sessions();
        return { count: sessions.length, busy: sessions.some(session => session.busy) };
      }
      case 'catalog':
        return [
          ...[...mcpEntries(ctx).values()].map(row => row.available ? row : { ...row, settings: null }),
          ...await official.list(),
        ];
      case 'official': {
        const controller = new AbortController();
        requests.set(msg.id, controller);
        try {
          return await official.request(msg.request, AbortSignal.any([controller.signal, AbortSignal.timeout(60000)]));
        } finally { requests.delete(msg.id); }
      }
      case 'register':
        release();
        enabled = msg.peers;
        dsh.use(enabled ? peers : undefined);
        if (!msg.servers.some(s => s.name === 'phone')) releasePhone();
        for (const { name, ...server } of msg.servers) {
          if (name === 'phone') {
            // Keep native caller attribution and all Android confirmation gates.
            const require = createRequire(new URL('../../../../dsh/package.json', import.meta.url));
            const client = await import(require.resolve('@deepseek-ai/dsh-mcp-client'));
            phone ??= ctx.plugin(client, { ...server, serverName: name, dshGoPhoneCaller: true, failOnStartupError: false });
          } else {
            clients.set(name, ctx.get('mcpManager').register(name, { ...server, transport: 'stdio' }));
          }
        }
        return enabled ? driver.sessions() : [];
      case 'driver':
        if (!enabled || !['open','deliver','stop','answer','read','setMode'].includes(msg.name)) throw new Error();
        return driver[msg.name](...msg.args);
      default: throw new Error();
    }
  }
  function receive(msg) {
    if (msg?.op === 'reply') return calls.get(msg.id)?.(msg);
    if (msg?.op === 'cancel-official') return requests.get(msg.id)?.abort();
    if (!['catalog','official','register','driver','activity'].includes(msg?.op)) return;
    dispatch(msg).then(result => send({ op: 'response', id: msg.id, result }),
      () => send({ op: 'response', id: msg.id, error: true }));
  }
  process.on('message', receive);
  ctx.effect(() => () => {
    process.off('message', receive);
    for (const controller of requests.values()) controller.abort();
    release(); releasePhone();
  }, 'mobile agent bridge');
}
