import { open, readdir, readFile, stat } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { dimensions } from './image-input.js';
import { MAX_AGENT_IMAGE_BYTES } from './image-bytes.js';
import { AgentError } from './errors.js';

async function rolloutImage(id, part, cwd) {
  const url = part.image_url;
  let bytes;
  if (part.type === 'local_image' && part.path && cwd) {
    const path = resolve(cwd, part.path);
    if ((await stat(path)).size > MAX_AGENT_IMAGE_BYTES) throw new AgentError('too-large', 'Image exceeds the size limit');
    bytes = await readFile(path);
  } else if (/^data:image\/[a-z]+;base64,/i.test(url)) {
    bytes = Buffer.from(url.slice(url.indexOf(',') + 1), 'base64');
  } else return;
  return { id, ...dimensions(bytes), bytes: bytes.length, read: async () => bytes };
}

export const codexImage = (sessionId, imageId, home) => scanRollout(sessionId, { imageId, home });

export async function codexPreview(sessionId, { limit, home, before }, loadCatalog) {
  const page = await scanRollout(sessionId, { limit, home, before });
  if (page && (page.paginated || limit != null || before != null)) return { ...page, paginated: true };
  const preview = await loadCatalog();
  if (!preview) return page && { ...page, paginated: true };
  if (!page) return preview;
  const pictures = new Map(page.events.filter(e => e.images).map(e => [e.anchor, e]));
  return { ...preview, events: preview.events.map(e => {
    const source = e.type === 'user.message' && pictures.get(e.anchor);
    return source ? { ...e, images: source.images, imageTime: source.imageTime ?? e.imageTime } : e;
  }) };
}

async function rolloutFiles(home) {
  const paths = new Map();
  for (const name of ['sessions', 'archived_sessions']) {
    const dir = join(home, name);
    const files = await readdir(dir, { recursive: true, withFileTypes: true }).catch(error => {
      if (error.code === 'ENOENT') return [];
      throw error;
    });
    for (const file of files) {
      if (!file.isFile()) continue;
      const id = /^rollout-.*-([a-f0-9-]{36})\.jsonl$/i.exec(file.name)?.[1];
      if (id) paths.set(id, paths.has(id) ? null : join(file.parentPath, file.name));
    }
  }
  return paths;
}

async function segments(home, sessionId) {
  const paths = await rolloutFiles(home);
  const parts = [];
  let base;
  while (sessionId) {
    const path = paths.get(sessionId);
    if (!path) break;
    paths.delete(sessionId);
    const file = await open(path, 'r');
    try {
      const { size } = await file.stat();
      const length = base?.end_byte_offset ?? size;
      if (!Number.isSafeInteger(length) || length <= 0 || length > size) break;
      const header = Buffer.alloc(Math.min(length, 1024 * 1024));
      await file.read(header, 0, header.length, 0);
      const end = header.indexOf(10);
      if (end < 0) break;
      const meta = JSON.parse(header.toString('utf8', 0, end));
      if (meta.type !== 'session_meta' || meta.payload?.id !== sessionId || meta.payload.history_mode !== 'paginated') break;
      parts.push({ path, sessionId, length, until: base?.end_ordinal_exclusive, cwd: meta.payload.cwd });
      base = meta.payload.history_base;
      sessionId = base?.end_byte_offset && base.thread_id;
    } finally {
      await file.close();
    }
  }
  return parts;
}

async function* completedItems(parts, size, before = size) {
  let startOfFile = size;
  const tail = Buffer.alloc(Math.min(size, 8 * 1024 * 1024));
  for (const { path, length, sessionId, until, cwd } of parts) {
    startOfFile -= length;
    if (before <= startOfFile) continue;
    const file = await open(path, 'r');
    try {
      for (let end = Math.min(length, before - startOfFile); end > 0;) {
        const offset = Math.max(0, end - tail.length);
        const { bytesRead } = await file.read(tail, 0, end - offset, offset);
        const page = tail.subarray(0, bytesRead);
        const last = page.lastIndexOf(10);
        let stop = last;
        while (stop > 0) {
          const start = page.lastIndexOf(10, stop - 1);
          if (start < 0) break;
          const lineEnd = startOfFile + offset + stop + 1;
          const line = page.subarray(start + 1, stop);
          stop = start;
          if (!line.subarray(0, 150).includes('"event_msg"')) continue;
          const { type, payload, ordinal, timestamp } = JSON.parse(line);
          if (type !== 'event_msg' || (until != null && ordinal >= until)) continue;
          if (payload.type === 'thread_rolled_back') return;
          if (payload.type === 'item_completed' && payload.thread_id === sessionId) yield { payload, lineEnd, cwd, timestamp };
        }
        end = offset + (stop >= 0 && stop < last ? stop + 1 : 0);
      }
    } finally {
      await file.close();
    }
  }
}

async function scanRollout(sessionId, { limit = 200, home = process.env.CODEX_HOME || join(homedir(), '.codex'), before, imageId }) {
  if (!/^[a-f0-9-]{36}$/i.test(sessionId)) return;
  const parts = await segments(home, sessionId);
  const size = parts.reduce((sum, part) => sum + part.length, 0);
  if (!size || before > size) return;
  const large = size > 64 * 1024 * 1024;
  const events = [];
  let bytes = 0, next;
  for await (const { payload, lineEnd, cwd, timestamp } of completedItems(parts, size, before)) {
    const item = payload.item;
    if (item?.type !== 'UserMessage' && item?.type !== 'AgentMessage') continue;
    const user = item.type === 'UserMessage';
    const text = item.content.filter(p => p.type === (user ? 'text' : 'Text')).map(p => p.text).join('');
    const images = [];
    if (user) {
      for (const [i, part] of item.content.entries()) {
        if (part.type !== 'image' && part.type !== 'local_image') continue;
        const id = item.id + '#' + i;
        if (imageId === id) return await rolloutImage(id, part, cwd);
        images.push({ id });
      }
    }
    if (imageId || (!text && !images.length)) continue;
    bytes += Buffer.byteLength(text);
    if (events.length >= limit || (events.length && bytes > 1024 * 1024)) {
      next = lineEnd;
      break;
    }
    const id = item.id || 'rollout-' + lineEnd;
    const common = { id, time: payload.completed_at_ms, anchor: id };
    if (images.length) {
      common.images = images;
      const time = payload.completed_at_ms ?? Date.parse(timestamp);
      if (time > 0) common.imageTime = time;
    }
    events.push(user
      ? { ...common, id: item.client_id ?? id, type: 'user.message', source: 'user', text, blocks: [] }
      : { ...common, type: 'assistant.message', canonical: true, attemptId: payload.turn_id && item.phase !== 'commentary' ? 'codex-turn:' + payload.turn_id : id,
          ...(item.phase === 'commentary' ? { phase: 'commentary' } : {}), blocks: [{ type: 'text', text }] });
  }
  if (events.length) return { paginated: large || parts.length > 1, hasEarlier: large || !!next, events: events.reverse(), next };
}
