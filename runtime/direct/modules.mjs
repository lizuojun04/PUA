import fs from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { registerHooks } from 'node:module';
import { createHash } from 'node:crypto';
import { posix } from 'node:path';
import { threadId } from 'node:worker_threads';

const realpath = fs.realpathSync.native;
const { openSync, closeSync, readFileSync, readlinkSync, fstatSync, statSync, constants } = fs;
const identityError = (cause) => Object.assign(new Error(
  'this file needs compatible launch; stop the engine and turn off Direct engine',
  cause === undefined ? undefined : { cause },
), { name: 'DshDirectModuleIdentityError', code: 'DSH_DIRECT_MODULE_IDENTITY' });

let nativeLoadSerial = 0n;

export function nativeDescriptorAlias(fd, thread, serial) {
  if (!Number.isSafeInteger(fd) || fd < 0 || !Number.isSafeInteger(thread) || thread < 0 ||
      typeof serial !== 'bigint' || serial < 1n) throw identityError();
  const encode = (value) => value.toString(2).replaceAll('0', './').replaceAll('1', 'fd/../');
  const alias = `/proc/self/${encode(BigInt(thread))}task/../${encode(serial)}fd/${fd}`;
  if (alias.length > 1024) throw identityError(new Error('native descriptor alias exceeds its path budget'));
  return alias;
}

export function installModules(paths, inventory = { schema: 1, files: {} }) {
  const providers = new Map([
    ['dsh-fs-local', 'fs-provider.mjs'],
    ['dsh-working-directory', 'cwd-provider.mjs'],
    ['dsh-sandbox-policy', 'policy-provider.mjs'],
    ['dsh-skill-filesystem', 'skills-provider.mjs'],
    ['dsh-host-directory-picker-browse', 'directory-picker-provider.mjs'],
  ].map(([name, adapter]) => [
    paths.toHost(`/opt/dsh/node_modules/@deepseek-ai/${name}/lib/index.js`),
    new URL(adapter, import.meta.url).href,
  ]));
  const providerParents = new Set([...providers.values()].map(fileURLToPath));
  if (inventory?.schema !== 1 || !inventory.files || typeof inventory.files !== 'object' || Array.isArray(inventory.files)) {
    throw identityError(new Error('native module inventory is missing or invalid'));
  }
  const nativeFiles = new Map(Object.entries(inventory.files).map(([file, digest]) => {
    if (!file.startsWith('/opt/dsh/node_modules/') || !file.endsWith('.node') ||
        posix.normalize(file) !== file || file.includes('\u0000') || !/^[a-f0-9]{64}$/u.test(digest)) throw identityError();
    return [paths.root + file, digest];
  }));
  function allowed(file) {
    if (paths.requiresProot(file) || !paths.containsExecutionPath(file)) throw identityError();
    return file;
  }
  function current(file) {
    try { return allowed(realpath(allowed(file))); }
    catch (error) { throw error.code === 'DSH_DIRECT_MODULE_IDENTITY' ? error : identityError(error); }
  }
  const sameIdentity = (a, b) => a.dev === b.dev && a.ino === b.ino;
  const sameContents = (a, b) => sameIdentity(a, b) && a.size === b.size &&
    a.mtimeNs === b.mtimeNs && a.ctimeNs === b.ctimeNs;

  function withFile(file, use, { preCheck = false } = {}) {
    const canonical = current(file);
    let fd;
    try {
      fd = openSync(canonical, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
      const fdPath = `/proc/self/fd/${fd}`;
      const before = fstatSync(fd, { bigint: true });
      if (!before.isFile()) throw identityError();
      function check() {
        if (allowed(readlinkSync(fdPath)) !== canonical ||
            current(file) !== canonical || !sameContents(before, fstatSync(fd, { bigint: true })) ||
            !sameIdentity(before, statSync(file, { bigint: true }))) throw identityError();
      }
      if (preCheck) check();
      const result = use(fd, canonical);
      check();
      return result;
    } finally {
      if (fd !== undefined) closeSync(fd);
    }
  }

  const hooks = registerHooks({
    resolve(specifier, context, nextResolve) {
      if (specifier.startsWith('file:')) {
        const url = new URL(specifier);
        const mapped = paths.toHost(fileURLToPath(url));
        if (mapped !== fileURLToPath(url)) {
          const replacement = pathToFileURL(mapped);
          replacement.search = url.search; replacement.hash = url.hash;
          specifier = replacement.href;
        }
      } else if (specifier.startsWith('/')) specifier = paths.toHost(specifier);
      const result = nextResolve(specifier, context);
      if (result.url?.startsWith('file:')) {
        const file = current(fileURLToPath(result.url));
        const parent = context.parentURL?.startsWith('file:') ? fileURLToPath(context.parentURL) : undefined;
        const provider = providerParents.has(parent) ? undefined : providers.get(file);
        if (provider) {
          const replacement = new URL(provider);
          const original = new URL(result.url);
          replacement.search = original.search; replacement.hash = original.hash;
          current(fileURLToPath(replacement));
          return { ...result, url: replacement.href };
        }
      }
      return result;
    },
    load(url, context, nextLoad) {
      if (!url.startsWith('file:')) return nextLoad(url, context);
      return withFile(fileURLToPath(url), (fd) => {
        if (context.format === 'addon') return nextLoad(url, context);
        const source = readFileSync(fd);
        const result = nextLoad(url, { ...context, source });
        return { ...result, source };
      }, { preCheck: context.format === 'addon' });
    },
  });

  const dlopen = process.dlopen;
  process.dlopen = function(module, filename, ...args) {
    if (typeof filename !== 'string') throw new TypeError('process.dlopen filename must be a string');
    return withFile(filename, (fd, canonical) => {
      const expected = nativeFiles.get(canonical);
      if (!expected || createHash('sha256').update(readFileSync(fd)).digest('hex') !== expected) throw identityError();
      return Reflect.apply(dlopen, this, [module, nativeDescriptorAlias(fd, threadId, ++nativeLoadSerial), ...args]);
    }, { preCheck: true });
  };
  return hooks;
}
