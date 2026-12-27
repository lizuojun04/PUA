import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { branchPrefix } from './fork.js';
import { AgentError } from './errors.js';

const bad = () => new AgentError('bad-request', 'Invalid session change');
const text = input => {
  if (typeof input !== 'string' || !input.trim()) throw bad();
  return input.trim();
};
export const titleEvent = title => ({ type: 'session.title', title, source: 'user' });
const assistant = (id, value) => ({ type: 'assistant.message', attemptId: id, canonical: true,
  blocks: [{ type: 'text', text: value }] });
const hidden = () => new AgentError('session-deleted','Session is no longer in this library');

export class SessionLibrary {
  #dir;
  #index;
  #rows;
  #writes = Promise.resolve();
  constructor(root) {
    this.#dir = join(root, 'conversations');
    this.#index = join(this.#dir, 'index.json');
  }
  get pending() { return this.#writes; }
  async ready() {
    // A title event may be followed immediately by detach and a catalog read.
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
      return changed;
    });
    this.#writes = task.catch(() => {});
    return task;
  }
  async fork(backend, messages, cwd, title) {
    const id = 'branch-' + randomUUID();
    const row = { id, cwd: text(cwd), forkTitle:text(title), updatedAt:Date.now() };

    await this.#write(join(this.#dir,id+'.json'),messages);
    await this.update(backend+'/'+id, () => row);
    return { id, cwd: row.cwd, title: row.forkTitle };
  }
  async edit(key, action, value, { rename, remove }) {
    return this.update(key, async row => {
      switch (action) {
        case 'rename': {
          const title = text(value);
          if (title.length > 1024) throw bad();
          if (!row.id || row.nativeId) await rename?.(title);
          return { ...row, title };
        }
        case 'pinned':
        case 'archived':
          if (typeof value !== 'boolean') throw bad();
          return { ...row, [action]:value };
        case 'delete':
          await remove(row);
          if (row.id) await rm(join(this.#dir,row.id+'.json'),{force:true});
          return { deleted:true, nativeId:row.nativeId };
        default: throw bad();
      }
    });
  }
  list(backend, cwd, rows) {
    const prefix = backend+'/';
    const projected = new Set(rows.map(item => item.id));
    const branches = [], internal = new Set(), aliases = new Map();
    for (const [key,row] of this.#rows) {
      if (!key.startsWith(prefix)) continue;
      if (row.nativeId && !row.id && !row.deleted) aliases.set(row.nativeId, key.slice(prefix.length));
      else if (row.nativeId) internal.add(row.nativeId);
      if (row.id && !projected.has(row.id) && (!cwd || cwd === row.cwd)) branches.push({ id:row.id, title:row.title || row.suggestedTitle || row.forkTitle, cwd:row.cwd, updatedAt:row.updatedAt });
    }
    return [...branches,...rows].flatMap(item => {
      if (aliases.has(item.id)) item = { ...item, id: aliases.get(item.id) };
      const row = this.#rows.get(prefix+item.id);
      if (row?.deleted || internal.has(item.id)) return [];
      const { titleSource, ...summary } = item;
      if (!row) return [summary];
      const native = !['fallback', 'prompt'].includes(titleSource) && item.title;
      const title = row.title || native || row.suggestedTitle || row.forkTitle || item.title;
      return [{ ...summary, title, pinned:!!row.pinned, archived:!!row.archived }];
    });
  }
  async open(key, readImage) {
    const row = this.get(key);
    if (!row?.id) return {};
    const messages = JSON.parse(await readFile(join(this.#dir,row.id+'.json'),'utf8'));
    const images = [];
    const events = messages.map((msg,i) => {
      const id = row.id + '-' + i;
      if (msg.role === 'assistant') return assistant(id,msg.text);
      const event = { type:'user.message', source:'user', text:msg.text, id, anchor:id };
      if (msg.images) {
        event.imageMarks = msg.images.map(img => img.mark);
        event.images = msg.images.map(({ origin, mark, ...img }, j) => ({
          ...img, id: id + '#' + j, origin, read: signal => readImage(origin, signal),
        }));
        images.push(...event.images);
      }
      return event;
    });
    const missing = row.missing ?? [];
    return { prefix: branchPrefix(events, missing), images, missing, events, first: !row.nativeId };
  }
  project(key, branch, events, { history = false, first = history } = {}) {
    const row = this.#rows.get(key);
    const result = first ? [...branch.events ?? []] : [];
    for (let e of events) {
      if (row?.title && e.type === 'session.title') continue;
      if (row?.title && e.type === 'session.ready') e = { ...e, title: row.title };
      if (branch.prefix && e.type === 'user.message' && e.text?.startsWith(branch.prefix)) {
        const text = e.text.slice(branch.prefix.length);
        const visible = { ...e, text, blocks: [{ type:'text', text }] };
        if (e.images) visible.images = e.images.slice(branch.images.length - branch.missing.length);
        e = visible;
      }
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
    if (first && row?.title) result.push(titleEvent(row.title));
    else if (first && (row?.suggestedTitle || row?.forkTitle) &&
        !result.some(e => (e.type === 'session.ready' || e.type === 'session.title') && e.title)) {
      result.push({ type: 'session.title', source: 'generated', title: row.suggestedTitle || row.forkTitle });
    }
    return result;
  }
}
