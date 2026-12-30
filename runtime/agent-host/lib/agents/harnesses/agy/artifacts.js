import { createHash } from 'node:crypto';
import { constants } from 'node:fs';
import { lstat, open, readdir } from 'node:fs/promises';
import { join } from 'node:path';

const suffix = '.metadata.json';

async function file(path) {
  const handle = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    if ((await handle.stat()).isFile()) return await handle.readFile();
  } finally { await handle.close(); }
}

export function artifacts(home, sessionId) {
  if (!home || !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(sessionId)) return;
  const root = join(home, '.gemini', 'antigravity-cli', 'brain', sessionId);
  async function load(id, preview) {
    if (!id || /[/\\\0]/.test(id) || id.startsWith('.') || id.endsWith(suffix)) return;
    const path = join(root, id);
    try {
      const raw = await file(path + suffix);
      if (!raw) return;
      const meta = JSON.parse(raw);
      if (meta?.userFacing !== true) return;
      const bytes = await file(path);
      if (!bytes) return;
      const version = createHash('sha256').update(raw).update(bytes).digest('hex');
      const item = { id, path, version, summary: meta.summary, updatedAt: meta.updatedAt };
      if (preview) {
        if (/\.(png|jpe?g|webp|gif|bmp)$/i.test(id)) item.image = bytes.toString('base64');
        else if (!bytes.includes(0)) item.text = bytes.toString();
      }
      return item;
    } catch (e) {
      if (!['ENOENT','ELOOP'].includes(e.code) && !(e instanceof SyntaxError)) throw e;
    }
  }
  async function present() {
    try { return (await lstat(root)).isDirectory(); }
    catch (e) { if (e.code !== 'ENOENT') throw e; }
  }
  return {
    async list() {
      if (!await present()) return [];
      const items = [];
      for (const name of await readdir(root)) {
        if (!name.endsWith(suffix)) continue;
        const item = await load(name.slice(0,-suffix.length), false);
        if (item) items.push(item);
      }
      return items.sort((a,b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
    },
    async read(id) {
      const item = await present() && await load(id, true);
      if (!item) throw new Error('Artifact unavailable in this conversation');
      return item;
    },
  };
}
