import fs from 'node:fs';
import { syncBuiltinESMExports } from 'node:module';
import { posix } from 'node:path';
import { isMainThread } from 'node:worker_threads';

export const ROOTS = ['/opt/dsh/', '/opt/node/', '/opt/pua/'];

export const PASS = Symbol('pass');

export function createBootCache({ roots = ROOTS, fsImpl = fs } = {}) {
  const lstat = fsImpl.lstatSync.bind(fsImpl);
  const canonical = fsImpl.realpathSync.native.bind(fsImpl.realpathSync);
  const logical = fsImpl.realpathSync.bind(fsImpl);
  const components = new Map();
  const missPaths = new Map();
  const manifests = new Map();
  const inRoots = (p) => roots.some((r) => (p + '/').startsWith(r));
  const cacheable = (p) => inRoots(p) || roots.some((r) => r.startsWith(p + '/'));
  const eligible = (p) => typeof p === 'string' && p.startsWith('/') && !p.endsWith('/') &&
    !/(?:^|\/)\.{1,2}(?:\/|$)/u.test(p) && inRoots(p);

  function real(p) {
    const cached = components.get(p);
    if (cached !== undefined) {
      return typeof cached === 'string' ? cached : cached.code !== undefined ? cached : cached.link;
    }
    const miss = missPaths.get(p);
    if (miss !== undefined) return miss;
    const parts = posix.resolve(p).split('/');
    const last = parts.length - 1;
    let cur = '';
    for (let i = 1; i <= last; i++) {
      const key = cur + '/' + parts[i];
      let hit = components.get(key);
      if (hit === undefined) {
        let st;
        try {
          st = lstat(key);
        } catch (error) {
          if (error?.code !== 'ENOENT' && error?.code !== 'ENOTDIR') return PASS;
          hit = { code: error.code, at: key };
          if (cacheable(cur)) {
            components.set(key, hit);
            if (key !== p) missPaths.set(p, hit);
          }
          return hit;
        }
        if (st.isSymbolicLink()) {
          let target;
          try {
            target = canonical(key);
            if (!inRoots(target) || logical(key) !== target) return PASS;
          } catch { return PASS; }
          hit = { link: target };
        } else {
          hit = key;
        }
        if (cacheable(key)) components.set(key, hit);
      }
      if (typeof hit === 'object') {
        if (hit.code !== undefined) {
          if (key !== p) missPaths.set(p, hit);
          return hit;
        }
        cur = hit.link;
        continue;
      }
      cur = hit;
    }
    return cur || '/';
  }

  return {
    eligible,
    real(p) {
      return eligible(p) ? real(p) : PASS;
    },
    manifest(p, read) {
      if (!eligible(p) || !p.endsWith('/package.json')) return PASS;
      let text = manifests.get(p);
      if (text === undefined) {
        if (typeof real(p) !== 'string') return PASS;
        text = read();
        manifests.set(p, text);
      }
      return text;
    },
    clear() {
      components.clear();
      missPaths.clear();
      manifests.clear();
    },
  };
}

function missing(code, syscall, path) {
  const text = code === 'ENOTDIR' ? 'not a directory' : 'no such file or directory';
  return Object.assign(new Error(`${code}: ${text}, ${syscall} '${path}'`), {
    errno: code === 'ENOTDIR' ? -20 : -2,
    code,
    syscall,
    path,
  });
}

const utf8 = (o) =>
  o === 'utf8' || o === 'utf-8' || (o !== null && typeof o === 'object' && /^utf-?8$/i.test(o.encoding ?? '') && o.flag === undefined);
const stringResult = (o) => o === undefined || o === 'utf8' || o === 'utf-8' || (o !== null && typeof o === 'object' && (o.encoding === undefined || /^utf-?8$/i.test(o.encoding)));

export function install({ roots = ROOTS, fsImpl = fs, stdout = process.stdout, maxMs = 120_000 } = {}) {
  const cache = createBootCache({ roots, fsImpl });
  const original = {
    realpathSync: fsImpl.realpathSync,
    native: fsImpl.realpathSync.native,
    existsSync: fsImpl.existsSync,
    readFileSync: fsImpl.readFileSync,
    write: stdout.write,
  };
  let active = true;

  function realpathSync(p, options) {
    if (active && stringResult(options)) {
      const hit = cache.real(p);
      if (typeof hit === 'string') return hit;
      if (hit !== PASS) throw missing(hit.code, 'lstat', hit.at);
    }
    return Reflect.apply(original.realpathSync, this, arguments);
  }
  realpathSync.native = function native(p, options) {
    if (active && stringResult(options)) {
      const hit = cache.real(p);
      if (typeof hit === 'string') return hit;
      if (hit !== PASS) throw missing(hit.code, 'realpath', p);
    }
    return Reflect.apply(original.native, this, arguments);
  };
  function existsSync(p) {
    if (active) {
      const hit = cache.real(p);
      if (hit !== PASS) return typeof hit === 'string';
    }
    return Reflect.apply(original.existsSync, this, arguments);
  }
  function readFileSync(p, options) {
    if (active && utf8(options)) {
      const args = arguments;
      const text = cache.manifest(p, () => Reflect.apply(original.readFileSync, this, args));
      if (text !== PASS) return text;
    }
    return Reflect.apply(original.readFileSync, this, arguments);
  }

  let timer;
  let tail = '';
  function uninstall() {
    if (!active) return;
    active = false;
    tail = '';
    cache.clear();
    clearTimeout(timer);
    if (fsImpl.realpathSync === realpathSync) fsImpl.realpathSync = original.realpathSync;
    if (fsImpl.existsSync === existsSync) fsImpl.existsSync = original.existsSync;
    if (fsImpl.readFileSync === readFileSync) fsImpl.readFileSync = original.readFileSync;
    if (stdout.write === watch) stdout.write = original.write;
  }
  function watch(chunk, ...rest) {
    const result = Reflect.apply(original.write, this, [chunk, ...rest]);
    const text = typeof chunk === 'string' ? chunk : ArrayBuffer.isView(chunk) ? Buffer.from(chunk.buffer, chunk.byteOffset, chunk.byteLength).toString() : String(chunk);
    const window = tail + text;
    if (window.includes('?token=')) uninstall();
    else tail = window.slice(-6);
    return result;
  }

  fsImpl.realpathSync = realpathSync;
  fsImpl.existsSync = existsSync;
  fsImpl.readFileSync = readFileSync;
  stdout.write = watch;
  if (fsImpl === fs) syncBuiltinESMExports();
  timer = setTimeout(uninstall, maxMs);
  timer.unref?.();
  return uninstall;
}

if (isMainThread && process.argv[2] === 'web' && process.env.DSH_GO_BOOT_CACHE !== '0') {
  try {
    const root = globalThis[Symbol.for('dsh.go.direct')]?.root;
    install({ roots: root ? ROOTS.map((path) => root + path) : ROOTS });
  } catch {
  }
}
