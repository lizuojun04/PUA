import { Duplex, PassThrough } from 'node:stream';
import { linkHive } from '../gateway/gateway.js';
import { addHost, checkAlias, diagnostic, hostList, removeHost, remote, withControl } from './ssh.js';

// A Hive route belongs to this Host. Closing its initiating terminal does not
// revoke it. An explicit unlink, a dropped transport or shutdown does.
export function hosts(pool, node) {
  const links = new Map();
  async function attach(alias, owner, step) {
    const ssh = await pool.acquire({ kind: 'ssh', alias }, owner);
    await ssh.prepare(step);
    if (owner.destroyed) throw Error('Host disconnected');
    step?.('Handshake with Hive');
    const child = withControl(ssh.address.controlPath, () =>
      remote(alias, 'exec "$HOME/.pua/bin/pua" peer', 'pipe'),
    );
    const reason = diagnostic(child);
    const stream = Duplex.from({ readable: child.stdout, writable: child.stdin });
    const ready = Promise.withResolvers();
    const timeout = setTimeout(() => ready.reject(Error('Hive handshake timed out')), 20000);
    owner.once('close', () => {
      stream.destroy();
      child.kill();
    });
    child.on('error', error => stream.destroy(error));
    child.on('close', () => stream.destroy());
    stream.once('close', () => {
      ready.reject(Error(reason() || 'Peer closed before the Hive handshake'));
      owner.destroy();
    });
    linkHive(node, stream, ready.resolve);
    try { await ready.promise; } finally { clearTimeout(timeout); }
    return { linked: true };
  }
  return async ({ action, alias }, step) => {
    if (action === 'list') {
      const rows = await hostList();
      for (const alias of links.keys()) {
        if (!rows.some((row) => row.alias === alias)) rows.push({ alias, saved: false });
      }
      return { hosts: rows.map((row) => ({ ...row, linked: !!links.get(row.alias)?.linked })) };
    }
    checkAlias(alias);
    if (action === 'unlink' || action === 'remove') {
      links.get(alias)?.owner.destroy();
      links.delete(alias);
      if (action === 'remove') await removeHost(alias);
      return {};
    }
    if (action === 'add') {
      const client = new PassThrough();
      try {
        const ssh = await pool.acquire({ kind: 'ssh', alias }, client);
        await ssh.prepare(step);
        step?.('Set up remote console');
        await withControl(ssh.address.controlPath, () => addHost(alias));
      } finally {
        client.destroy();
      }
      return {};
    }
    if (action !== 'link') throw Error('Unknown host action');
    if (links.has(alias)) return links.get(alias).ready;
    const owner = new PassThrough();
    owner.once('close', () => {
      if (links.get(alias)?.owner === owner) links.delete(alias);
    });
    const entry = { owner, linked: false };
    entry.ready = attach(alias, owner, step).then(result => {
      entry.linked = true;
      return result;
    }, error => {
      owner.destroy();
      throw error;
    });
    links.set(alias, entry);
    return entry.ready;
  };
}
