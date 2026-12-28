import { fileURLToPath, pathToFileURL } from 'node:url';
import { pluginManifests } from './plugin-manifests.js';
import { join } from 'node:path';

// A search is a single stateless invocation. Only shipped sources may receive search terms.
export async function loadDirectories(root, report) {
  const sources = new Map();
  for (const { dir, manifest } of pluginManifests(root, report, ['directory'])) {
    try {
      if (!manifest.dependencies.every(id => sources.has(id)) || manifest.directory.entry !== 'source.js') throw Error();
      const source = await import(pathToFileURL(join(dir, manifest.directory.entry)).href);
      if (typeof source.page !== 'function' || typeof source.summary !== 'function') throw Error();
      const { id, name, directory: { packageKind } } = manifest;
      sources.set(id, { ...source, info: { id, name, packageKind } });
    } catch { report(dir, 'directory plugin unavailable'); }
  }
  return sources;
}

export const directories = await loadDirectories(fileURLToPath(new URL('./directories/', import.meta.url)),
  (dir, reason) => process.emitWarning(dir + ': ' + reason));

export const directorySources = [...directories.values()].map(s => s.info)
  .sort((a, b) => Number(!!a.packageKind) - Number(!!b.packageKind));
