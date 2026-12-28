import { lstatSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

// Only metadata is shared by the client and Host. Code never crosses this boundary.
export function pluginManifests(root, report) {
  let folders;
  try { folders = readdirSync(root, { withFileTypes: true }); }
  catch (error) {
    if (error.code !== 'ENOENT') report(root, error.code);
    return [];
  }
  const plugins = new Map();
  for (const folder of folders) {
    if (!folder.isDirectory() || folder.name.startsWith('.')) continue;
    const dir = join(root, folder.name);
    let manifest;
    try {
      const file = join(dir, 'plugin.json');
      if (!lstatSync(file).isFile()) throw new Error('expected regular manifest');
      manifest = JSON.parse(readFileSync(file, 'utf8'));
    }
    catch (error) { report(dir, error.code || 'invalid JSON'); continue; }
    const { id, name, apiVersion } = manifest ?? {};
    if (apiVersion !== 1 || typeof id !== 'string' || !/^[a-z][a-z0-9_-]*$/.test(id) ||
        typeof name !== 'string' || !name.trim() || /\p{Cc}/u.test(name)) {
      report(dir, 'invalid plugin identity or API version');
    } else if (plugins.has(id)) {
      report(dir, 'duplicate plugin id ' + id);
      plugins.set(id, null);
    } else {
      plugins.set(id, { dir, manifest });
    }
  }
  return [...plugins.keys()].sort().map(id => plugins.get(id)).filter(Boolean);
}
