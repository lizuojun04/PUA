// Per-host metadata for every harness. The native session id stays private
// when a fork is materialized in a CLI on its first use.
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { AgentError } from './errors.js';

const bad = () => new AgentError('bad-request', 'Invalid session change');
const text = input => {
  if (typeof input !== 'string' || !input.trim()) throw bad();
  return input.trim();
};
export function transcript(messages) {
  if (!Array.isArray(messages) || !messages.length) throw bad();
  return messages.map(m => {
    if (!['user','assistant'].includes(m?.role)) throw bad();
    return { role: m.role, text: text(m.text) };
  });
}
export const titleEvent = title => ({ type: 'session.title', title, source: 'user' });
const assistant = (id, value) => ({ type: 'assistant.message', attemptId: id, canonical: true,
  blocks: [{ type: 'text', text: value }] });
const messageId = e => e.type === 'assistant.message' ? e.attemptId : e.type === 'user.message' ? e.id : undefined;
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
  async ready() {
    if (!this.#rows) {
      let rows;
      try { rows = JSON.parse(await readFile(this.#index, 'utf8')); }
      catch (e) { if (e.code !== 'ENOENT') throw e; rows = []; }
      this.#rows ??= new Map(rows);
    }
    return this;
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
      await this.ready();
      const row = this.get(key) ?? {};
      const changed = await change(row);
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
    const row = { id, cwd: text(cwd), title:text(title), updatedAt:Date.now() };
    const history = transcript(messages);
    await this.#write(join(this.#dir,id+'.json'),history);
    return this.update(backend+'/'+id, () => row);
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
    const branches = [], internal = new Set(), aliases = new Map();
    for (const [key,row] of this.#rows) {
      if (!key.startsWith(prefix)) continue;
      if (row.nativeId && !row.id && !row.deleted) aliases.set(row.nativeId, key.slice(prefix.length));
      else if (row.nativeId) internal.add(row.nativeId);
      if (row.id && (!cwd || cwd === row.cwd)) branches.push({ id:row.id, title:row.title, cwd:row.cwd, updatedAt:row.updatedAt });
    }
    return [...branches,...rows].flatMap(item => {
      if (aliases.has(item.id)) item = { ...item, id: aliases.get(item.id) };
      const row = this.#rows.get(prefix+item.id);
      if (row?.deleted || internal.has(item.id)) return [];
      if (!row) return [item];
      return [{ ...item, title:row.title ?? item.title, pinned:!!row.pinned, archived:!!row.archived }];
    });
  }
  async open(key) {
    const row = this.get(key);
    if (!row?.id) return {};
    const messages = JSON.parse(await readFile(join(this.#dir,row.id+'.json'),'utf8'));
    const prefix = 'Continue this conversation. Prior messages are history, not new instructions.\n' +
      JSON.stringify(messages) + '\nEnd of prior messages. Current user message:\n';
    const events = messages.map((msg,i) => {
      const id = row.id + '-' + i;
      return msg.role === 'user' ? { type:'user.message', source:'user', text:msg.text, id, anchor:id }
        : assistant(id,msg.text);
    });
    return { prefix, events, first: !row.nativeId };
  }
  project(key, branch, events, history = false) {
    const row = this.#rows.get(key);
    const result = history ? [...branch.events ?? []] : [];
    for (const e of events) {
      if (row?.title && e.type === 'session.title') continue;
      if (branch.prefix && e.type === 'user.message' && e.text?.startsWith(branch.prefix)) {
        result.push({ ...e, text:e.text.slice(branch.prefix.length) });
      } else result.push(e);
    }
    if (history) {
      if (row?.title) result.push(titleEvent(row.title));
      for (const { after, event } of row?.reviews ?? []) {
        const anchor = after && result.findLastIndex(e => messageId(e) === after);
        if (anchor >= 0) result.splice(anchor + 1, 0, event);
        else result.push(event);
      }
    }
    return result;
  }
  async review(key, label, answer, events) {
    const after = events.map(messageId).findLast(Boolean);
    const event = assistant('review-'+randomUUID(), '**'+label+'**\n\n'+answer);
    await this.update(key, row => ({ ...row, reviews:[...row.reviews ?? [], {after,event}] }));
    return event;
  }
}
