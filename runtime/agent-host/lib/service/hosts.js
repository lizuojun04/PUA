import { PassThrough } from 'node:stream';
import { addHost, checkAlias, hostList, withControl } from './ssh.js';

import { HostDirectory, sshAlias } from './host-directory.js';

export function hosts(pool, directory = new HostDirectory(), changed = () => {}) {
  const links = new Map();
  async function attach(alias, owner, step) {
    const ssh = await pool.acquire({ kind: 'ssh', alias }, owner);
    await ssh.prepare(step);
    if (owner.destroyed) throw Error('Host disconnected');
    step?.('Handshake with Hive');
    await ssh.presence.connect();
    return { linked: true };
  }
  return async (message, step) => {
    const { action, alias, id } = message;
    if (action === 'directory') return { records: directory.display(await directory.read()) };
    if (action === 'save' || (action === 'remove' && id)) {
      const before = await directory.read();
      const records = await directory.change(message);
      for (const old of before) {
        if (old.auth === 'openSsh' && !records.some(h => h.auth === old.auth && h.host === old.host))
          links.get(old.host)?.owner.destroy();
      }
      return { records: directory.display(records) };
    }
    if (action === 'list') {
      const records = await directory.read();
      const rows = await hostList(records);
      for (const row of records) {
        if (row.auth !== 'openSsh') rows.push({ alias: ':' + row.id, name: row.name, desktop: true, saved: true });
      }
      for (const alias of links.keys()) {
        if (!rows.some((row) => row.alias === alias)) rows.push({ alias, saved: false });
      }
      return { hosts: rows.map((row) => ({ ...row, name: row.desktop ? row.name : directory.name(row.alias) || row.alias, linked: !!links.get(row.alias)?.linked })) };
    }
    checkAlias(alias);
    if (action === 'unlink' || action === 'remove') {
      if (action === 'remove') await directory.change(message);
      links.get(alias)?.owner.destroy();
      if (links.delete(alias)) changed();
      return {};
    }
    if (action === 'add') {
      const client = new PassThrough();
      try {
        const ssh = await pool.acquire({ kind: 'ssh', alias }, client);
        await ssh.prepare(step);
        step?.('Set up remote console');
        await withControl(ssh.address.controlPath, () => addHost(alias));
        await directory.change({ action: 'add', record: sshAlias(alias) });
      } finally {
        client.destroy();
      }
      return {};
    }
    if (action !== 'link') throw Error('Unknown host action');
    if (links.has(alias)) return links.get(alias).ready;
    const owner = new PassThrough();
    owner.once('close', () => {
      if (links.get(alias)?.owner === owner) { links.delete(alias); changed(); }
    });
    const entry = { owner, linked: false };
    entry.ready = attach(alias, owner, step).then(result => {
      entry.linked = true;
      changed();
      return result;
    }, error => {
      owner.destroy();
      throw error;
    });
    links.set(alias, entry);
    return entry.ready;
  };
}
