import { EventEmitter } from 'node:events';
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { hostname } from 'node:os';
import { join } from 'node:path';
import { AgentError } from './errors.js';

export class HostName extends EventEmitter {
  constructor(root) {
    super();
    this.root = root;
    this.file = join(root, 'host-name');
    try { this.override = readFileSync(this.file, 'utf8').trim(); }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
  }

  get value() { return this.override || hostname(); }

  view() { return { hostName: this.value, hostname: hostname() }; }

  rename(input) {
    if (typeof input !== 'string' || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(input) || Array.from(input.trim()).length > 64)
      throw new AgentError('bad-request', 'Use a single line of up to 64 characters for the Host name.');
    const name = input.trim();
    if (name === (this.override || '')) return this.view();
    if (name) {
      mkdirSync(this.root, { recursive: true, mode: 0o700 });
      writeFileSync(this.file + '.tmp', name, { mode: 0o600 });
      renameSync(this.file + '.tmp', this.file);
    } else {
      rmSync(this.file, { force: true });
    }
    this.override = name;
    this.emit('change');
    return this.view();
  }
}
