import { Duplex, PassThrough } from 'node:stream';
import { linkHive } from '../gateway/gateway.js';
import { addHost, checkAlias, hostList, removeHost, remote, withControl } from './ssh.js';

// A Hive route belongs to this Host. Closing its initiating terminal does not
// revoke it. An explicit unlink, a dropped transport or shutdown does.
export function hosts(pool, node) {
  const links = new Map();
  async function attach(alias, owner) {
    const ssh = await pool.acquire({ kind: 'ssh', alias }, owner);
    await ssh.prepare();
    if (owner.destroyed) throw Error('Host disconnected');
    const child = withControl(ssh.address.controlPath, () =>
      remote(alias, 'exec "$HOME/.pua/bin/pua" peer', ['pipe', 'pipe', 'ignore']),
    );
    const stream = Duplex.from({ readable: child.stdout, writable: child.stdin });
    const ready = new Promise((resolve, reject) => {
      stream.once('data', resolve);
      stream.once('close', () => reject(Error('Hive link disconnected')));
    });
    owner.once('close', () => {
      stream.destroy();
      child.kill();
    });
    child.on('error', () => stream.destroy());
    child.on('close', () => stream.destroy());
    stream.once('close', () => owner.destroy());
    linkHive(node, stream);
    await ready;
    return { linked: true };
  }
  return async ({ action, alias }) => {
    if (action === 'list') {
      const rows = await hostList();
      for (const alias of links.keys()) {
        if (!rows.some((row) => row.alias === alias)) rows.push({ alias, saved: false });
      }
      return { hosts: rows.map((row) => ({ ...row, linked: links.has(row.alias) })) };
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
        await ssh.prepare();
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
    const ready = attach(alias, owner).catch((error) => {
      owner.destroy();
      throw error;
    });
    links.set(alias, { owner, ready });
    return ready;
  };
}
