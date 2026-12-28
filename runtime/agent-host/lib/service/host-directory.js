import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { checkAlias } from './ssh.js';

const fields = ['id', 'name', 'host', 'user', 'auth', 'workingDirectory', 'hostKeyType', 'hostKeyFingerprint'];

function entry(input) {
  const row = Object.fromEntries(fields.filter(k => typeof input?.[k] === 'string').map(k => [k, input[k]]));
  if (!row.id || !row.host || !['openSsh','privateKey','password'].includes(row.auth)) throw Error('Invalid SSH host');
  if (row.auth === 'openSsh') {
    checkAlias(row.host);
    row.name = row.host;
  }
  row.port = input.port ?? 22;
  if (!Number.isInteger(row.port) || row.port < 1 || row.port > 65535) throw Error('Invalid SSH port');
  row.user ??= '';
  row.name ||= row.host;
  row.compression = input.compression !== false;
  return row;
}

export function sshAlias(host) {
  return entry({ id: 'ssh:' + host, host, auth: 'openSsh' });
}

export class HostDirectory {
  #pending = Promise.resolve();
  #listeners = new Set();
  #entries;
  constructor(root = join(homedir(), '.pua')) {
    this.root = root;
    this.file = join(root, 'ssh-hosts.json');
    this.cache = join(root, 'ssh-names.json');
    try { this.names = new Map(JSON.parse(readFileSync(this.cache, 'utf8'))); }
    catch (error) {
      if (error.code !== 'ENOENT') throw error;
      this.names = new Map();
    }
  }

  name(alias) { return this.names.get(alias)?.name; }

  // Index only authenticated routes. Display names never select an SSH target.
  remember(alias, { hostId: id, hostName: name }) {
    if (!id || !name) return;
    const old = this.names.get(alias);
    if (old?.id === id && old.name === name) return;
    this.names.set(alias, { id, name });
    for (const row of this.names.values()) if (row.id === id) row.name = name;
    try {
      mkdirSync(this.root, { recursive: true, mode: 0o700 });
      writeFileSync(this.cache + '.tmp', JSON.stringify([...this.names]), { mode: 0o600 });
      renameSync(this.cache + '.tmp', this.cache);
    } catch (error) { console.warn('Cannot cache SSH host names:', error.code); }
    for (const send of this.#listeners) send(this.#entries || []);
  }

  display(rows) {
    return rows.map(row => row.auth === 'openSsh' ? { ...row, name: this.name(row.host) || row.host } : row);
  }

  subscribe(send) {
    this.#listeners.add(send);
    return () => this.#listeners.delete(send);
  }

  read() { return this.change({ action: 'list' }); }
  change(message) {
    const next = this.#pending.then(() => this.#apply(message));
    this.#pending = next.catch(() => {});
    return next;
  }

  async #apply({ action, record, id, alias }) {
    if (!this.#entries) {
      try { this.#entries = JSON.parse(await readFile(this.file, 'utf8')).map(entry); }
      catch (error) {
        if (error.code !== 'ENOENT') throw error;
        this.#entries = [];
      }
    }
    if (action === 'list') return this.#entries;
    let rows = [...this.#entries];
    if (action === 'remove') {
      rows = rows.filter(r => id ? r.id !== id : r.auth !== 'openSsh' || r.host !== alias);
      if (rows.length === this.#entries.length) throw Error('Unknown saved host');
    } else {
      const row = entry(record);
      const same = rows.findIndex(r => r.id === row.id ||
        (row.auth === 'openSsh' && r.auth === row.auth && row.host === r.host));
      if (same < 0) rows.push(row);
      else if (action === 'save') {
        if (rows[same].id !== row.id) throw Error('SSH alias already saved');
        rows[same] = row;
      }
    }
    if (action === 'add' && rows.length === this.#entries.length) return rows;
    await mkdir(this.root, { recursive: true, mode: 0o700 });
    await writeFile(this.file + '.tmp', JSON.stringify(rows), { mode: 0o600 });
    await rename(this.file + '.tmp', this.file);
    this.#entries = rows;
    for (const send of this.#listeners) send(rows);
    return rows;
  }
}
