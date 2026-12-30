import { fileURLToPath, pathToFileURL } from 'node:url';
import { join } from 'node:path';
import { pluginManifests } from './plugin-manifests.js';

const root = fileURLToPath(new URL('./harnesses/', import.meta.url));
export const bundledPlugins = new Map();
const warn = (dir, reason) => process.emitWarning(dir + ': ' + reason);
const active = new Set();
for (const { dir, manifest } of pluginManifests(root, warn, ['harness'])) {
  const { id, name, harness, dependencies } = manifest;
  try {
    if (!dependencies.every(dep => active.has(dep)) || !harness || !(harness.acp || harness.native)) throw Error();
    const services = harness.driver ? await loadEntry(dir, harness.driver) : {};
    bundledPlugins.set(id, {
      ...harness, name, dir, id, slug: id, services, dependencies,
      ...(harness.acp && { acp: { key: id, label: name, ...harness.acp } }),
    });
    active.add(id);
  } catch { warn(dir, 'invalid bundled harness or driver failed'); }
}
const ordered = [...bundledPlugins].sort(([, a], [, b]) => a.order - b.order);
bundledPlugins.clear();
for (const [id, plugin] of ordered) bundledPlugins.set(id, plugin);
export const customChannel = id => id.startsWith('custom-') || id.startsWith('plugin:');

export function loadEntry(dir, file) { return import(pathToFileURL(join(dir, file)).href); }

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

function harnessEntry({ module, preset }, context, harness, hooks) {
  const { acp, entry, defaultModes, loginHint } = harness;
  const { id: backend, name } = context;
  const install = distribution(harness.install);
  if ((entry !== undefined && entry !== 'adapter.mjs') ||
      (defaultModes !== undefined && !strings(defaultModes)) ||
      (loginHint !== undefined && typeof loginHint !== 'string')) throw Error();
  if (acp && (typeof acp.command !== 'string' || !acp.command.trim() || acp.command.includes('\0') ||
      !strings(acp.args ?? []) || !strings(acp.versionArgs ?? []))) throw Error();
  return async () => {
    const adapter = acp ? module.createAcpBackend(preset({
      key: backend, label: name, command: acp.command, args: acp.args ?? [],
      ...(acp.versionArgs && { versionArgs: acp.versionArgs }),
    }), backend) : await hooks.create(context);
    if (adapter.id !== backend || !adapter.descriptor?.label || typeof adapter.open !== 'function' ||
        typeof adapter.detect !== 'function') throw Error();
    const policy = { channelBinding: !!acp, kind: acp ? 'acp' : 'native', defaultModes, loginHint, ...adapter.policy, ...hooks.policy };
    if (policy.nativePlugins !== undefined) {
      const { program, prefix, verbs, extraBin, catalog } = policy.nativePlugins;
      if (!strings(prefix) || (program !== undefined && (!strings([program]) || !program)) ||
          (extraBin !== undefined && (!strings([extraBin]) || !extraBin || extraBin.includes(':'))) ||
          !verbs || typeof verbs !== 'object' || Array.isArray(verbs) ||
          (catalog !== undefined && (!verbs.list || typeof catalog?.all !== 'function' ||
            (catalog.local !== undefined && typeof catalog.local !== 'function'))) ||
          Object.entries(verbs).some(([id, argv]) => !id.trim() || !strings(argv) || !argv.length)) {
        throw new Error('invalid plugin manager');
      }
    }
    if (hooks.auth) {
      policy.authenticate = request => hooks.auth({ ...context, ...request });
      policy.managedLogin = true;
    }
    if (policy.channelBinding) Object.defineProperty(adapter, 'channelBinding', { value: true });
    return { adapter, policy, install };
  };
}

export async function loadHostPlugins(root, options) {
  const { report, register, extensions } = options;
  const installs = new Map();
  for (const { dir, manifest } of pluginManifests(join(root, 'plugins'), report, ['harness','provider','panels'])) {
    const { id, name, harness, dependencies, capabilities } = manifest;
    const scope = extensions.scope(id, dir, report);
    try {
      if (!dependencies.every(dep => extensions.active.has(dep))) throw Error();
      const backend = harness ? 'plugin:' + id : id;
      const context = Object.freeze({ id: backend, name, root, pluginId: id, apiVersion: 1,
        capabilities: Object.freeze(capabilities), dependencies: Object.freeze(dependencies), signal: scope.signal });
      const entry = manifest.entry ?? harness?.entry;
      if (entry !== undefined && !['adapter.mjs','plugin.mjs'].includes(entry)) throw Error();
      const hooks = entry ? await loadEntry(dir, entry) : {};
      const create = harness && harnessEntry(options, context, harness, hooks);
      const commit = extensions.prepare(manifest, hooks);
      scope.deactivate = () => hooks.deactivate?.(context);
      scope.cleanup = await hooks.activate?.(context);
      if (scope.cleanup != null && typeof scope.cleanup !== 'function') throw Error();
      if (create) {
        const { adapter, policy, install } = await create();
        register(adapter, policy, scope);
        if (install) installs.set(backend, install);
      }
      commit(scope);
    } catch {
      await scope.close();
      report(dir, 'invalid plugin, unavailable dependency or activation failed');
    }
  }
  return installs;
}
