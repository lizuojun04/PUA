import { createHash } from 'node:crypto';
import { createWriteStream } from 'node:fs';
import { mkdir, mkdtemp, readdir, rename, rm, stat, utimes } from 'node:fs/promises';
import { homedir } from 'node:os';
import { isAbsolute, join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { fileChunks, videoResponse, workspacePath } from './media-source.js';

const budget = 256 * 1024 * 1024;
const tooLarge = () => Error('Video exceeds the 256 MiB local copy cache. Use c for its path.');
const missing = e => { if (e.code !== 'ENOENT') throw e; };

async function trim(root, keep, total) {
  const files = [];
  for (const dir of await readdir(root, { withFileTypes: true })) {
    if (!dir.isDirectory() || !/^video-[a-f0-9]{64}$/.test(dir.name)) continue;
    const folder = join(root, dir.name);
    if (folder === keep) continue;
    const [name] = await readdir(folder).catch(missing) ?? [];
    if (!name) continue;
    const info = await stat(join(folder, name)).catch(missing);
    if (!info) continue;
    files.push({ folder, time: info.mtimeMs, size: info.size });
    total += info.size;
  }
  files.sort((a, b) => a.time - b.time);
  for (const [i, file] of files.entries()) {
    if (total <= budget && files.length - i < 100) break;
    await rm(file.folder, { recursive: true, force: true });
    total -= file.size;
  }
}

async function persist(source, signal, name, version, length) {
  if (length > budget) throw tooLarge();
  const cache = process.env.XDG_CACHE_HOME;
  const root = join(cache && isAbsolute(cache) ? cache : join(homedir(), '.cache'), 'pua', 'clipboard');
  await mkdir(root, { recursive: true, mode: 0o700 });
  const folder = key => join(root, 'video-' + key);
  const hash = createHash('sha256').update(name);
  const key = version && hash.update(version).digest('hex');
  if (key) {
    const file = join(folder(key), name);
    if ((await stat(file).catch(missing))?.size === length) {
      const now = new Date();
      await utimes(file, now, now);
      return file;
    }
  }

  const tmp = await mkdtemp(join(root, '.download-'));
  try {
    let size = 0;
    await pipeline(source, async function* (stream) {
      for await (const chunk of stream) {
        size += chunk.length;
        if (size > budget) throw tooLarge();
        if (!key) hash.update(chunk);
        yield chunk;
      }
    }, createWriteStream(join(tmp, name), { mode: 0o600 }), { signal });
    if (!size || (Number.isFinite(length) && length !== size)) throw Error('Incomplete video download');
    const dest = folder(key || hash.digest('hex'));
    await rename(tmp, dest).catch(async e => {
      if (e.code !== 'ENOTEMPTY' && e.code !== 'EEXIST') throw e;
      await rename(join(tmp, name), join(dest, name));
    });
    await trim(root, dest, size);
    return join(dest, name);
  } finally {
    await rm(tmp, { recursive: true, force: true });
  }
}

export async function videoFile(app, url, name, signal) {
  if (/^https?:/i.test(url)) {
    const response = await videoResponse(app, url, signal);
    try {
      if (response.statusCode !== 200 || !/^(video\/|application\/octet-stream)/i.test(response.headers['content-type'])) {
        throw Error('Expected a complete video response');
      }
      return await persist(response, signal, name, null, Number(response.headers['content-length']));
    } finally { response.destroy(); }
  }

  const { key, link, id } = app;
  if (!key) throw Error('Missing session');
  const path = workspacePath(app, url);
  const meta = await link.call({ op: 'workspace', key, action: 'stat', path });
  signal.throwIfAborted();
  if (link === app.links.get('')) return meta.absolutePath;
  const version = JSON.stringify([id, meta.absolutePath, meta.version]);
  return persist(fileChunks(link, key, path, meta, signal), signal, name, version, meta.bytes);
}
