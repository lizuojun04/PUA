import { fileURLToPath, pathToFileURL } from 'node:url';
import { join } from 'node:path';
import { pluginManifests } from './plugin-manifests.js';

const root = fileURLToPath(new URL('./harnesses/', import.meta.url));
const builtins = pluginManifests(root, (dir, reason) => process.emitWarning(dir + ': ' + reason))
  .map(({ dir, manifest: { id, name, harness } }) => ({
    ...harness, dir, id: harness.acp ? 'acp:' + id : id, slug: id,
    ...(harness.acp && { acp: { key: id, label: name, ...harness.acp } }),
  })).sort((a, b) => a.order - b.order);

export const bundledPlugins = new Map(builtins.map(plugin => [plugin.id, plugin]));
export const customChannel = id => id.startsWith('acp:custom-') || id.startsWith('acp:plugin-');

export const loadEntry = (dir, file) => import(pathToFileURL(join(dir, file)).href);

const strings = values => Array.isArray(values) && values.every(s => typeof s === 'string' && !s.includes('\0'));
function distribution(install) {
  if (install === undefined) return;
  const { packages } = install;
  if (install.kind !== 'npm-global' || !Array.isArray(packages) || !packages.length ||
      !packages.every(p => typeof p?.name === 'string' && /^(?:@[a-z0-9._-]+\/)?[a-z0-9][a-z0-9._-]*$/.test(p.name) &&
        typeof p.version === 'string' && /^\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(p.version))) {
    throw new Error('invalid distribution');
  }
  return { kind: 'npm-global', packages: packages.map(({ name, version }) => ({ name, version })) };
}

// This directory belongs to the local Host operator. It is separate from UI packs,
// workspace files and all remotely writable plugin settings.
export async function loadHostPlugins(root, { module, preset, register, report }) {
  const installs = new Map();
  for (const { dir, manifest } of pluginManifests(join(root, 'plugins'), report)) {
    const { id, name, harness } = manifest;
    try {
      const { acp, entry, defaultModes, loginHint } = harness;
      const key = 'plugin-' + id;
      const backend = acp ? 'acp:' + key : 'plugin:' + id;
      const install = distribution(harness.install);
      if ((entry !== undefined && entry !== 'adapter.mjs') ||
          (defaultModes !== undefined && !strings(defaultModes)) ||
          (loginHint !== undefined && typeof loginHint !== 'string')) throw new Error('invalid harness');
      if (acp && (typeof acp.command !== 'string' || !acp.command.trim() || acp.command.includes('\0') ||
          !strings(acp.args ?? []) || !strings(acp.versionArgs ?? []))) throw new Error('invalid ACP command');
      const hooks = entry ? await loadEntry(dir, entry) : {};
      const context = { id: backend, name, root };
      const adapter = acp ? module.createAcpBackend(preset({
        key, label: name, command: acp.command, args: acp.args ?? [],
        ...(acp.versionArgs && { versionArgs: acp.versionArgs }),
      })) : await hooks.create(context);
      if (adapter.id !== backend || !adapter.descriptor?.label || typeof adapter.open !== 'function' ||
          typeof adapter.detect !== 'function') throw new Error('invalid adapter');
      const policy = { defaultModes, loginHint, ...adapter.policy, ...hooks.policy };
      if (hooks.auth) {
        policy.authenticate = request => hooks.auth({ ...context, ...request });
        policy.managedLogin = true;
      }
      register(adapter, policy);
      if (install) installs.set(backend, install);
    } catch {
      // Errors from third-party code may include credentials or terminal control characters.
      report(dir, 'invalid harness plugin or entry failed');
    }
  }
  return installs;
}
