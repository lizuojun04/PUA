import { lstatSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

// Only metadata is shared by the client and Host. Code never crosses this boundary.
const key = /^[a-z][a-z0-9_-]*$/;
const kinds = ['harness', 'provider', 'panels', 'directory', 'theme', 'icons', 'markdown'];
const ids = a => Array.isArray(a) && a.every(id => typeof id === 'string' && key.test(id)) && new Set(a).size === a.length;

export function pluginOrder(entries, report) {
  const remaining = new Map(entries.map(e => [e.manifest.id, e]));
  const ready = new Map();
  while (remaining.size) {
    const before = remaining.size;
    for (const [id, entry] of remaining) {
      const { dependencies } = entry.manifest;
      if (!dependencies.every(dep => ready.has(dep))) continue;
      ready.set(id, entry);
      remaining.delete(id);
    }
    if (remaining.size === before) {
      for (const { dir } of remaining.values()) report(dir, 'missing or cyclic plugin dependency');
      break;
    }
  }
  return [...ready.values()];
}

export function pluginManifests(root, report, allowed = kinds) {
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
      const declared = kinds.filter(k => Object.hasOwn(manifest, k));
      const { dependencies = [], capabilities = declared } = manifest;
      const incompatible = !ids(dependencies) || !ids(capabilities) ||
        capabilities.some(k => !declared.includes(k)) || declared.some(k => !capabilities.includes(k)) ||
        !declared.some(k => allowed.includes(k));
      if (incompatible) {
        report(dir, 'invalid capabilities or dependencies');
        plugins.set(id, null);
      } else plugins.set(id, { dir, manifest: { ...manifest, dependencies, capabilities } });
    }
  }
  return pluginOrder([...plugins.keys()].sort().map(id => plugins.get(id)).filter(Boolean), report);
}
