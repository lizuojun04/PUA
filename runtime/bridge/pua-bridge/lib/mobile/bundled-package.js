import { existsSync, readFileSync } from 'node:fs';
import { mkdir, mkdtemp, rename, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';

// Keep an offline installer for the patched APK version. Only the harness
// package is removed. Its dependencies are also used by the connector service.
export async function bundledPackage(prefix, dataRoot, name) {
  const path = join(prefix, 'node_modules', name);
  const archive = join(dataRoot, 'bundled-' + name.split('/').at(-1) + '.tgz');
  const manifest = join(path, 'package.json');
  const tar = () => createRequire(join(prefix, 'package.json'))('tar');
  const installed = () => existsSync(manifest) && !existsSync(archive);
  async function remove() {
    await mkdir(dataRoot, { recursive: true, mode: 0o700 });
    const tmp = await mkdtemp(join(dataRoot, '.pack-'));
    try {
      const file = join(tmp, 'package.tgz');
      await tar().c({ gzip: true, cwd: path, file, strict: true }, ['.']);
      await rename(file, archive);
      await rm(path, { recursive: true });
    } finally { await rm(tmp, { recursive: true, force: true }); }
  }
  // A new APK can replace /opt. Keep the user's choice and refresh their installer.
  if (existsSync(archive) && existsSync(manifest)) await remove();
  return {
    detect: () => installed()
      ? { installed: true, status: 'ready', version: JSON.parse(readFileSync(manifest, 'utf8')).version }
      : { installed: false, status: 'not-installed' },
    uninstall: () => installed() ? { target: name, remove } : undefined,
    async install() {
      if (installed()) return { ok: true };
      const tmp = await mkdtemp(join(dirname(path), '.install-'));
      try {
        await tar().x({ file: archive, cwd: tmp, strict: true });
        if (JSON.parse(readFileSync(join(tmp, 'package.json'), 'utf8')).name !== name) throw new Error('invalid-package');
        await rename(tmp, path);
        await rm(archive);
        return { ok: true };
      } finally { await rm(tmp, { recursive: true, force: true }); }
    },
  };
}
