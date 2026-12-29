import { constants } from 'node:fs';
import { open, opendir, realpath, stat } from 'node:fs/promises';
import { isAbsolute, join, relative, resolve, sep } from 'node:path';
import { sandboxPath, sandboxRoot } from './sandbox-links.js';
import { imageSize, mediaPoster, mediaType } from './media.js';
import { AgentError } from './errors.js';

const windowBytes = 2 * 1024 * 1024;
const failure = code => new AgentError('workspace-file/' + code, code);
const inside = (root, path) => {
  const rel = relative(root, path);
  return rel !== '..' && !rel.startsWith('..' + sep) && !isAbsolute(rel);
};

function metadata(absolutePath, info) {
  const version = [info.dev, info.ino, info.size, info.mtimeNs, info.ctimeNs].join(':');
  return { absolutePath, version, bytes: Number(info.size) };
}

async function linkedFile(path) {
  try {
    return (await stat(path)).isFile();
  } catch (error) {
    if (['ENOENT', 'ENOTDIR', 'ELOOP', 'EACCES', 'EPERM'].includes(error.code)) return false;
    throw error;
  }
}

async function list(path) {
  const entries = [];
  for await (const item of await opendir(path)) {
    if (entries.length === 2000) return { entries, truncated: true };
    const file = item.isFile() || (item.isSymbolicLink() && await linkedFile(join(path, item.name)));
    const type = item.isDirectory() ? 'directory' : file ? 'file' : 'other';
    entries.push({ name: item.name, type });
  }
  return { entries };
}

async function search(root, query) {
  const matches = [], folders = [''];
  while (folders.length) {
    const dir = folders.pop();
    if (!inside(root, await realpath(join(root, dir)))) continue;
    for await (const item of await opendir(join(root, dir))) {
      if (item.name === '.git') continue;
      const path = dir ? dir + '/' + item.name : item.name;
      if (item.isDirectory() && item.name !== 'node_modules') folders.push(path);
      if (item.name.toLowerCase().includes(query)) {
        if (item.isSymbolicLink() && !await linkedFile(join(root, path))) continue;
        matches.push({ path, kind: item.isDirectory() ? 'directory' : 'file' });
        if (matches.length === 100) return { matches };
      }
    }
  }
  return { matches };
}

async function textPage(file, offset, limit) {
  if (!Number.isSafeInteger(offset) || offset < 1 || !Number.isSafeInteger(limit) || limit < 1 || limit > 5000) {
    throw failure('bad-request');
  }
  let line = 1, pending = '', size = 0;
  const lines = [];
  for await (const chunk of file.createReadStream({ encoding: 'utf8', autoClose: false })) {
    if (chunk.includes('\0')) throw failure('not-text');
    const parts = (pending + chunk).split('\n');
    pending = parts.pop();
    for (const part of parts) {
      if (line++ < offset) continue;
      if (lines.length === limit) return { text: lines.join('\n'), lines: lines.length, eof: false };
      size += Buffer.byteLength(part) + 1;
      if (size > windowBytes) throw failure('too-large');
      lines.push(part.replace(/\r$/, ''));
    }
    if (lines.length === limit && pending) return { text: lines.join('\n'), lines: lines.length, eof: false };
    if (Buffer.byteLength(pending) + size > windowBytes) throw failure('too-large');
  }
  if (pending && line >= offset) lines.push(pending);
  return { text: lines.join('\n'), lines: lines.length, eof: true };
}

const measured = new Map();
function measurement(version, send) {
  if (!send) return;
  if (measured.has(version)) {
    send(measured.get(version));
    return;
  }
  return size => {
    if (!size?.width || !size.height) return;
    if (measured.size >= 1024) measured.delete(measured.keys().next().value);
    measured.set(version, size);
    send(size);
  };
}

export async function workspaceFiles(cwd, { action, path = '', query, offset, length, limit }, sandboxFiles, onSize) {
  if (!cwd || !isAbsolute(cwd)) throw failure('not-found');
  if (typeof path !== 'string' || path.includes('\0')) throw failure('bad-request');
  try {
    const sandbox = /^sandbox:/i.test(path);
    const target = sandbox ? sandboxPath(path) : resolve(cwd, path);
    const linked = sandbox || inside(sandboxRoot, target);
    if (linked && (!sandboxFiles?.has(target) || !['stat', 'read', 'bytes', 'poster'].includes(action))) {
      throw failure('outside-workspace');
    }
    if (action === 'list' || action === 'search') {
      if (!inside(cwd, target)) throw failure('outside-workspace');
      const root = await realpath(cwd);
      if (action === 'search') {
        if (typeof query !== 'string' || !query.trim()) throw failure('bad-request');
        return await search(root, query.trim().toLowerCase());
      }
      const directory = await realpath(target);
      if (!inside(root, directory)) throw failure('outside-workspace');
      return await list(directory);
    }
    const canonical = await realpath(target);
    if ((linked || inside(sandboxRoot, canonical)) && canonical !== target) throw failure('outside-workspace');
    const info = await stat(canonical, { bigint: true });
    if (!info.isFile() && (action !== 'stat' || linked || !inside(cwd, target))) throw failure('not-allowed');
    if (action === 'stat') return metadata(target, info);
    const file = await open(canonical, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    try {
      const meta = metadata(target, await file.stat({ bigint: true }));
      if (action === 'poster') {
        if (!mediaType(target)) throw failure('not-allowed');
        return { ...meta, ...await mediaPoster(file.fd, undefined, measurement('poster:' + meta.version, onSize)) };
      }
      if (action === 'read') return { ...meta, ...await textPage(file, offset, limit), offset };
      if (action !== 'bytes' || !Number.isSafeInteger(offset) || offset < 0 ||
          !Number.isSafeInteger(length) || length <= 0 || length > windowBytes) throw failure('bad-request');
      const measure = offset === 0 && measurement(meta.version, onSize);
      const buffer = Buffer.allocUnsafe(length);
      let bytesRead = 0;
      if (measure) {
        bytesRead = (await file.read(buffer, 0, Math.min(length, 65536), 0)).bytesRead;
        measure(imageSize(buffer.subarray(0, bytesRead)));
      }
      if (bytesRead < length && offset + bytesRead < meta.bytes) {
        bytesRead += (await file.read(buffer, bytesRead, length - bytesRead, offset + bytesRead)).bytesRead;
      }
      return { ...meta, data: buffer.toString('base64', 0, bytesRead), offset, eof: offset + bytesRead >= meta.bytes };
    } finally { await file.close(); }
  } catch (error) {
    if (error instanceof AgentError) throw error;
    throw failure(({ ENOENT: 'not-found', ENOTDIR: 'not-directory', EACCES: 'not-allowed', EPERM: 'not-allowed' })[error.code] ?? 'read-failed');
  }
}
