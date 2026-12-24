import { createServer } from 'node:net';
import { once } from 'node:events';
import { spawn } from 'node:child_process';
import { mkdtemp, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { checkAlias, diagnostic, ensureRemote, ssh, withControl, remote, peer } from './ssh.js';
import { sshPresence } from './ssh-presence.js';
import { multiplex } from './multiplex.js';

export class Connections {
  #entries = new Map();
  constructor(transports) {
    this.transports = transports;
  }
  list() {
    return Array.from(this.#entries.values(), ({ kind, alias, clients }) => ({ kind, alias, clients: clients.size }));
  }
  async acquire({ kind, alias }, client) {
    if (typeof alias !== 'string' || !alias || typeof kind !== 'string' || !Object.hasOwn(this.transports, kind))
      throw Error('Unsupported connection type');
    const id = JSON.stringify([kind, alias]);
    let entry = this.#entries.get(id);
    if (!entry) {
      const clients = new Set();
      const close = () => {
        if (this.#entries.get(id) !== entry) return;
        this.#entries.delete(id);
        entry.open.then(
          (link) => link.close(),
          () => {},
        );
        for (const view of clients) view.destroy();
      };
      const open = this.transports[kind](alias);
      entry = { kind, alias, clients, open, close };
      this.#entries.set(id, entry);
      open.then(
        (link) => link.done.then(close),
        () => {
          if (this.#entries.get(id) === entry) this.#entries.delete(id);
        },
      );
    }
    const current = entry;
    current.clients.add(client);
    client.once('close', () => {
      current.clients.delete(client);
      if (!current.clients.size && this.#entries.get(id) === current) current.close();
    });
    return current.open;
  }
  close() {
    for (const entry of this.#entries.values()) entry.close();
  }
}

export async function openSsh(alias, hive) {
  checkAlias(alias);
  const dir = await mkdtemp(join(tmpdir(), 'pua-'));
  const controlPath = join(dir, 's');
  const master = spawn('ssh', [...ssh, '-oControlPersist=no', '-M', '-S', controlPath, '-N', '--', alias], {
    stdio: ['ignore', 'ignore', 'pipe'],
  });
  const reason = diagnostic(master);
  const done = new Promise((resolve) => {
    master.on('error', resolve);
    master.on('close', resolve);
  });
  const presence = sshPresence(alias, controlPath, hive);
  let relay,
    closed = false;
  function close() {
    if (closed) return;
    closed = true;
    presence.close();
    relay?.kill();
    master.kill();
  }
  done
    .then(() => {
      close();
      return rm(dir, { force: true, recursive: true });
    })
    .catch(() => {});
  const until = Date.now() + 20000;
  while (!(await stat(controlPath).catch(() => null))?.isSocket()) {
    if (closed || Date.now() > until) {
      close();
      const detail = reason() || (closed ? 'SSH exited before opening the control socket' : 'Connection timed out');
      throw Error(`OpenSSH could not connect to ${alias}. ${detail}`);
    }
    await delay(40);
  }
  let pending, preparing;
  function prepare(step) {
    return (preparing ??= withControl(controlPath, () => ensureRemote(alias, { step })).finally(() => {
      preparing = undefined;
    }));
  }
  async function link() {
    await prepare();
    if (closed) throw Error('SSH disconnected');
    presence.start();
    relay = remote(alias, 'exec "$HOME/.pua/bin/pua" relay', ['pipe', 'pipe', 'ignore']);
    relay.on('error', close);
    relay.on('close', close);
    return multiplex(relay.stdout, relay.stdin);
  }
  return {
    address: { controlPath },
    done,
    close,
    prepare,
    presence,
    channel: () =>
      (pending ??= withControl(controlPath, link).catch((e) => {
        pending = undefined;
        throw e;
      })),
  };
}

export async function openComputer({ wire, token }) {
  const sockets = new Set();
  const server = createServer((socket) => {
    const stream = wire.open('agents');
    sockets.add(socket);
    const end = () => {
      stream.destroy();
      socket.destroy();
      sockets.delete(socket);
    };
    socket.on('error', end).on('close', end);
    stream.on('close', end).on('error', end);
    socket.pipe(stream).pipe(socket);
  });
  const ended = Promise.withResolvers();
  wire.once('close', ended.resolve);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const port = server.address().port;
  let pending;
  const open = async () => {
    const socket = await peer('/pua/relay', { token, url: 'http://127.0.0.1:' + port });
    socket.once('close', () => {
      pending = undefined;
    });
    return multiplex(socket, socket);
  };
  return {
    address: { port, token },
    done: ended.promise,
    channel: () =>
      (pending ??= open().catch((e) => {
        pending = undefined;
        throw e;
      })),
    close() {
      wire.off('close', ended.resolve);
      server.close();
      for (const socket of sockets) socket.destroy();
    },
  };
}
