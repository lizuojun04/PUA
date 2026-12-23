import { hostname } from 'node:os';

export class Presence {
  #remote = new Map();
  #subscriptions = new Map();
  #timer;
  #pending;
  #last;
  #disposed = false;

  constructor(node, read, logger) {
    this.node = node;
    this.read = read;
    this.logger = logger;
    node.onNodes = cards => {
      for (const [id, sub] of this.#subscriptions) {
        if (node.reaches(id)) continue;
        sub.close();
        this.#subscriptions.delete(id);
        this.#remote.delete(id);
      }
      for (const id of cards.keys()) {
        if (id === node.id || this.#subscriptions.has(id) || !node.reaches(id)) continue;
        const sub = node.subscribe(id + '/hive', {}, entries => {
          for (const [, { here }] of entries) {
            if (here?.id === id && Array.isArray(here.agents) && Array.isArray(here.sessions)) this.#remote.set(id, here);
          }
        });
        this.#subscriptions.set(id, sub);
      }
    };
    this.look();
  }

  look() {
    if (this.#disposed || this.#timer) return;
    this.#timer = setTimeout(() => {
      this.#timer = undefined;
      this.snapshot().catch(e => this.logger?.warn?.(e.message));
    }, 120);
    this.#timer.unref();
  }

  async snapshot() {
    this.#pending ??= this.read().finally(() => { this.#pending = undefined; });
    const here = { id: this.node.id, name: hostname(), ...await this.#pending };
    const text = JSON.stringify(here);
    if (!this.#disposed && text !== this.#last) {
      this.#last = text;
      this.node.feed('hive').append({ here }, { k: 'here', x: 'here' });
    }
    return { devices: [here, ...this.#remote.values()] };
  }

  dispose() {
    this.#disposed = true;
    clearTimeout(this.#timer);
    this.node.onNodes = () => {};
    for (const sub of this.#subscriptions.values()) sub.close();
  }
}
