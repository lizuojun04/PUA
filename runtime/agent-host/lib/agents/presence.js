import { hostname } from 'node:os';

function deviceStatus({ id, name, phone, agents: list, sessions: rows }) {
  const sessions = rows.filter(row => typeof row?.agent === 'string').map(({ agent, busy, waiting }) => ({ agent, busy: !!busy, waiting: !!waiting }));
  const agents = list.filter(a => typeof a?.id === 'string' && typeof a.label === 'string').map(({ id, label }) => {
    const live = sessions.filter(s => s.agent === id);
    const state = live.some(s => s.waiting) ? 'Waiting' : live.some(s => s.busy) ? 'Working' : 'Ready';
    return { id, label, state };
  });
  return { id, name, phone: !!phone, agents, sessions };
}

export class Presence {
  #remote = new Map();
  #subscriptions = new Map();
  #listeners = new Set();
  #aliases = new Map();
  #errors = new Map();
  #timer;
  #pending;
  #last;
  #here;
  #disposed = false;

  constructor(node, read, logger) {
    this.node = node;
    node.feed('hive');
    this.read = read;
    this.logger = logger;
    node.onNodes = cards => {
      for (const [id, sub] of this.#subscriptions) {
        if (node.reaches(id)) continue;
        sub.close();
        this.#subscriptions.delete(id);
        if (this.#remote.delete(id)) this.#notify();
      }
      for (const id of cards.keys()) {
        if (id === node.id || this.#subscriptions.has(id) || !node.reaches(id)) continue;
        const sub = node.subscribe(id + '/hive', {}, entries => {
          for (const [, { here }] of entries) {
            if (here?.id !== id || typeof here.name !== 'string' || !Array.isArray(here.agents) || !Array.isArray(here.sessions)) continue;
            this.#remote.set(id, deviceStatus(here));
            this.#notify();
          }
        });
        this.#subscriptions.set(id, sub);
      }
    };
    this.look();
  }

  unavailable(name, reason) {
    if (reason) this.#errors.set(name, reason);
    else if (!this.#errors.delete(name)) return;
    this.#notify();
  }

  alias(id, name) {
    this.#errors.delete(name);
    this.#aliases.set(id, name);
    this.#notify();
    return () => {
      if (this.#aliases.get(id) === name) this.#aliases.delete(id);
      this.#notify();
    };
  }

  #view() {
    return { devices: [this.#here, ...Array.from(this.#remote.values(), device => ({
      ...device, name: this.#aliases.get(device.id) || device.name,
    })), ...Array.from(this.#errors, ([name, error]) => ({
      id: 'ssh:' + name, name, error, sessions: [], agents: [],
    }))] };
  }

  get devices() { return this.#here && this.#view().devices; }

  #notify() {
    if (!this.#here || !this.#listeners.size) return;
    const view = this.#view();
    for (const listener of this.#listeners) listener(view);
  }

  subscribe(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  look() {
    if (this.#disposed || this.#timer) return;
    this.#timer = setTimeout(() => {
      this.#timer = undefined;
      this.snapshot().catch(e => { if (!this.#disposed) this.logger?.warn?.(e.message); });
    }, 120);
    this.#timer.unref();
  }

  async snapshot(owner = false) {
    this.#pending ??= this.read().finally(() => { this.#pending = undefined; });
    const here = deviceStatus({ id: this.node.id, name: hostname(), ...await this.#pending });
    const text = JSON.stringify(here);
    if (!this.#disposed && text !== this.#last) {
      this.#last = text;
      this.#here = here;
      this.node.feed('hive').append({ here }, { k: 'here', x: 'here' });
      this.#notify();
    }
    return owner ? this.#view() : { devices: [here, ...this.#remote.values()] };
  }

  dispose() {
    this.#disposed = true;
    this.#listeners.clear();
    clearTimeout(this.#timer);
    this.node.onNodes = () => {};
    for (const sub of this.#subscriptions.values()) sub.close();
  }
}
