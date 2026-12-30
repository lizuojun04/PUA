import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { AgentError } from './errors.js';

const bad = () => new AgentError('bad-request', 'Invalid session change');
const text = input => {
  if (typeof input !== 'string' || !input.trim()) throw bad();
  return input.trim();
};
export const titleEvent = title => ({ type: 'session.title', title, source: 'user' });
const hidden = () => new AgentError('session-deleted','Session is no longer in this library');

export class SessionLibrary {
  #dir;
  #index;
  #rows;
  #aliases;
  #writes = Promise.resolve();
  constructor(root) {
    this.#dir = join(root, 'conversations');
    this.#index = join(this.#dir, 'index.json');
  }
  get pending() { return this.#writes; }
  async ready() {
    await this.#writes;
    return this.#load();
  }
  async #load() {
    if (!this.#rows) {
      let rows;
      try { rows = JSON.parse(await readFile(this.#index, 'utf8')); }
      catch (e) { if (e.code !== 'ENOENT') throw e; rows = []; }
      this.#rows ??= new Map(rows);
    }
    return this;
  }
  metadata() {
    const result = {};
    for (const [key, row] of this.#rows ?? []) {
      if (row.deleted) result[key] = { deleted: true };
      else if (row.title) result[key] = { title: row.title };
    }
    return result;
  }
  resolve(backend, id) {
    if (!this.#aliases) {
      this.#aliases = new Map();
      for (const [key, row] of this.#rows) {
        if (row.nativeId) this.#aliases.set(key.slice(0,key.indexOf('/')+1) + row.nativeId, key);
      }
    }
    const key = backend + '/' + id;
    return this.#aliases.get(key) ?? key;
  }
  get(key) {
    const row = this.#rows.get(key);
    if (row?.deleted) throw hidden();
    return row;
  }
  async #write(path, data) {
    await mkdir(this.#dir, { recursive:true, mode:0o700 });
    const tmp = path + '.' + randomUUID();
    try {
      await writeFile(tmp, JSON.stringify(data), {mode:0o600});
      await rename(tmp,path);
    } finally { await rm(tmp,{force:true}); }
  }
  update(key, change) {
    const task = this.#writes.then(async () => {
      await this.#load();
      const row = this.get(key) ?? {};
      const changed = await change(row);
      if (changed === row) return row;
      const next = new Map(this.#rows);
      next.set(key, changed);
      await this.#write(this.#index, [...next]);
      this.#rows = next;
      if (row.nativeId !== changed.nativeId) this.#aliases = undefined;
      return changed;
    });
    this.#writes = task.catch(() => {});
    return task;
  }
  async edit(key, action, value, { rename, archive, remove }) {
    return this.update(key, async row => {
      switch (action) {
        case 'rename': {
          const title = text(value);
          if (title.length > 1024) throw bad();
          await rename(title);
          return { ...row, title };
        }
        case 'pinned':
        case 'archived':
          if (typeof value !== 'boolean') throw bad();
          if (action === 'archived') await archive(value);
          return { ...row, [action]:value };
        case 'delete':
          await remove(row);
          return { deleted:true, nativeId:row.nativeId };
        default: throw bad();
      }
    });
  }
  list(backend, cwd, rows) {
    const prefix = backend+'/';
    return rows.flatMap(item => {
      const key = this.resolve(backend, item.id);
      if (key !== prefix + item.id) item = { ...item, id: key.slice(prefix.length) };
      const row = this.#rows.get(key);
      if (row?.deleted) return [];
      const { titleSource, ...summary } = item;
      if (!row) return [summary];
      const native = !['fallback', 'prompt'].includes(titleSource) && item.title;
      const title = native || row.title || row.suggestedTitle || row.forkTitle || item.title;
      return [{ ...summary, title, pinned:!!row.pinned, archived:item.archived ?? !!row.archived }];
    });
  }
  project(key, events, { history = false, first = history } = {}) {
    const row = this.#rows.get(key);
    const result = [];
    for (let e of events) {
      const layout = history && e.type === 'user.message' && row?.layouts?.[e.id];
      if (layout?.marks) {
        const images = e.images ?? [];
        const exact = layout.ids && images.some(image => layout.ids.includes(image.id));
        e = { ...e, imageMarks: layout.marks, images: layout.marks.map((_, i) =>
          (exact ? images.find(image => image.id === layout.ids[i]) : images[i]) ?? {
            id: e.id + '#missing-' + i,
            read: async () => { throw new AgentError('not-found', 'Image not found'); },
          }) };
      }
      result.push(e);
    }
    const title = row?.title || row?.suggestedTitle || row?.forkTitle;
    if (first && title &&
        !result.some(e => (e.type === 'session.ready' || e.type === 'session.title') && e.title)) {
      result.push(row.title ? titleEvent(title) : { type: 'session.title', source: 'generated', title });
    }
    return result;
  }
}
