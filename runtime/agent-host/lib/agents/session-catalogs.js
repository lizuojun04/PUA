import { isDeepStrictEqual } from 'node:util';

export class SessionCatalogs {
  #entries = new Map();

  constructor(read) {
    this.read = read;
  }

  watch(backend, cwd, send) {
    const key = JSON.stringify([backend, cwd]);
    let entry = this.#entries.get(key);
    if (!entry) {
      entry = { backend, cwd, listeners: new Set() };
      this.#entries.set(key, entry);
    }
    entry.listeners.add(send);
    if (entry.last) send(entry.last);
    if (!entry.pending && !entry.timer) void this.#refresh(entry);
    return () => {
      entry.listeners.delete(send);
      if (entry.listeners.size) return;
      clearTimeout(entry.timer);
      if (this.#entries.get(key) === entry) this.#entries.delete(key);
    };
  }

  invalidate(backend) {
    for (const entry of this.#entries.values()) {
      if (entry.backend !== backend) continue;
      entry.last = undefined;
      if (entry.pending) entry.dirty = true;
    }
  }

  changed(backend) {
    for (const entry of this.#entries.values()) {
      if (backend && backend !== entry.backend) continue;
      if (entry.pending) entry.dirty = true;
      else this.#schedule(entry, 150);
    }
  }

  #schedule(entry, ms) {
    clearTimeout(entry.timer);
    entry.timer = setTimeout(() => this.#refresh(entry), ms);
    entry.timer.unref();
  }

  async #refresh(entry) {
    entry.pending = true;
    let retry = true;
    const publish = frame => {
      if (entry.dirty || isDeepStrictEqual(entry.last, frame)) return;
      entry.last = frame;
      for (const listener of entry.listeners) listener(frame);
    };
    try {
      const sessions = await this.read(entry.backend, entry.cwd, rows => {
        if (!entry.last && rows.length) publish({ sessions: rows });
      });
      retry = !sessions.length && entry.last?.sessions?.length !== 0;
      publish({ sessions });
    } catch {
      publish({ sessions: entry.last?.sessions, error: 'Session list unavailable' });
    } finally {
      entry.pending = false;
      if (entry.listeners.size) {
        this.#schedule(entry, entry.dirty ? 150 : retry ? 5000 : 30000);
        entry.dirty = false;
      }
    }
  }

  dispose() {
    for (const entry of this.#entries.values()) {
      clearTimeout(entry.timer);
      entry.listeners.clear();
    }
    this.#entries.clear();
  }
}
