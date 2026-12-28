import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { HostName } from './host-name.js';
import { AgentError } from './errors.js';

const invalid = () => new AgentError('bad-request', 'Invalid Host preference');
function text(value) {
  if (typeof value !== 'string' || !value || value.includes('\0')) throw invalid();
  return value;
}
function patch(previous, changes) {
  const next = structuredClone(previous);
  if ('defaultAgent' in changes) next.defaultAgent = changes.defaultAgent === null ? null : text(changes.defaultAgent);
  if ('base' in changes) next.base = changes.base === null ? null : text(changes.base);
  if (changes.backend !== undefined) {
    const backend = text(changes.backend);
    const values = { ...(Object.hasOwn(next.defaults, backend) ? next.defaults[backend] : {}) };
    for (const key of ['model', 'mode', 'effort']) {
      if (Object.hasOwn(changes, key)) values[key] = changes[key] === null ? null : text(changes[key]);
    }
    next.defaults = { ...next.defaults, [backend]: values };
  }
  if (changes.folder !== undefined) {
    const folder = text(changes.folder);
    if (changes.remember) next.recent = [folder, ...next.recent.filter(p => p !== folder)].slice(0, 30);
    if (typeof changes.pinned === 'boolean')
      next.pins = [...(changes.pinned ? [folder] : []), ...next.pins.filter(p => p !== folder)];
    if ('group' in changes) {
      if (changes.group === null) delete next.groups[folder];
      else next.groups = { ...next.groups, [folder]: text(changes.group) };
    }
  }
  return next;
}

export class HostState {
  #pending = Promise.resolve();
  #preferences;
  #listeners = new Set();
  #revision = 0;
  #config = 0;
  directoryRevision = 0;
  #timer;
  constructor(root, snapshot, ready) {
    this.ready = ready;
    this.root = root;
    this.name = new HostName(root);
    this.name.on('change', () => this.changed());
    this.file = join(root, 'preferences.json');
    this.snapshot = snapshot;
  }

  get pending() { return this.#pending; }
  preferences(changes, expectedDefault) {
    const action = this.#pending.then(async () => {
      if (!this.#preferences) {
        try { this.#preferences = JSON.parse(await readFile(this.file, 'utf8')); }
        catch (e) {
          if (e.code !== 'ENOENT') throw e;
          this.#preferences = { defaults: {}, pins: [], recent: [], groups: {} };
        }
      }
      if (changes === undefined || (expectedDefault !== undefined && this.#preferences.defaultAgent !== expectedDefault)) return this.#preferences;
      if (!changes || typeof changes !== 'object' || Array.isArray(changes)) throw invalid();
      const next = patch(this.#preferences, changes);
      if (JSON.stringify(next) === JSON.stringify(this.#preferences)) return this.#preferences;
      await mkdir(this.root, { recursive: true });
      await writeFile(this.file + '.tmp', JSON.stringify(next), { mode: 0o600 });
      await rename(this.file + '.tmp', this.file);
      this.#preferences = next;
      this.changed();
      return next;
    });
    this.#pending = action.catch(() => {});
    return action;
  }

  changed(config = false) {
    if (config) this.#config++;
    this.#revision++;
    if (!this.#listeners.size || this.#timer) return;
    this.#timer = setTimeout(() => {
      this.#timer = undefined;
      const view = this.view();
      for (const send of this.#listeners) send(view);
    }, 80);
    this.#timer.unref();
  }

  view() {
    return { op: 'host-state', revision: this.#revision, config: this.#config,
      ...this.name.view(), directoryRevision: this.directoryRevision, preferences: this.#preferences, ...this.snapshot() };
  }

  async watch(send, signal) {
    await Promise.all([this.preferences(), this.ready()]);
    if (signal.aborted) return;
    this.#listeners.add(send);
    signal.addEventListener('abort', () => this.#listeners.delete(send), { once: true });
    send(this.view());
  }

  dispose() {
    clearTimeout(this.#timer);
    this.#listeners.clear();
  }
}
