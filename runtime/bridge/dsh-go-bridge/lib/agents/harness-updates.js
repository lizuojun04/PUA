import { lstatSync, readFileSync, realpathSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { homedir } from 'node:os';
import { agyRelease, installationOf } from './agent-install.js';
import { installPrefix, uninstallPlan } from './agent-uninstall.js';
import { claudeSdkInstalledVersion } from './claude-sdk.js';
import { AgentError } from './errors.js';

const externalPackages = {
  'acp:gemini': '@google/gemini-cli', 'acp:opencode': 'opencode-ai',
  'acp:qwen': '@qwen-code/qwen-code', 'acp:dsh': '@deepseek-ai/dsh',
};
const versionPattern = /^\d+\.\d+\.\d+(?:-[\w.-]+)?$/;

export function compareVersions(a, b) {
  const parts = value => value.replace(/^v/, '').split(/[.-]/);
  const x = parts(a), y = parts(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if (x[i] === y[i]) continue;
    if (x[i] === undefined) return i === 3 ? 1 : -1;
    if (y[i] === undefined) return i === 3 ? -1 : 1;
    if (/^\d+$/.test(x[i]) && /^\d+$/.test(y[i])) return Number(x[i]) - Number(y[i]);
    return x[i].localeCompare(y[i]);
  }
  return 0;
}

function sameFile(a, b) {
  try { return realpathSync(a) === realpathSync(b); } catch { return false; }
}

function installedPackage(prefix, name) {
  if (!prefix) return;
  try {
    const manifest = JSON.parse(readFileSync(join(prefix, 'lib/node_modules', name, 'package.json'), 'utf8'));
    if (manifest.name === name) return manifest.version;
  } catch { /* externally installed command */ }
}

function targetOf(row, module, root, env) {
  const { id, executablePath: file } = row;
  const spec = installationOf(id, module);
  if (!row.installed) return;
  if (id === 'claude') {
    const current = claudeSdkInstalledVersion(root);
    if (current) return { current, spec, managed: true, packages: ['@anthropic-ai/claude-agent-sdk'] };
    return;
  }
  if (!file) return;
  const managed = Boolean(!row.overridePath && installPrefix && uninstallPlan(id, root) &&
    sameFile(file, join(installPrefix, 'bin', basename(file))));
  const current = (managed && spec?.packages && installedPackage(installPrefix, spec.packages[0].name)) || row.version;
  const base = { spec, current, file, managed };
  if (id === 'acp:agy' && spec) {
    const local = join(homedir(), '.local/bin/agy');
    const standalone = !row.overridePath && file === local && lstatSync(file, { throwIfNoEntry: false })?.isFile();
    return { ...base, destination: managed ? agyRelease.dir : standalone ? dirname(file) : undefined };
  }
  if (!row.overridePath && id === 'codex' && sameFile(file, join(env.CODEX_HOME || join(homedir(), '.codex'), 'packages/standalone/current/bin/codex')))
    return { ...base, standalone: true, packages: ['@openai/codex'] };
  const packages = spec?.packages?.map(p => p.name) ?? (externalPackages[id] && [externalPackages[id]]);
  if (packages) return { ...base, packages, prefix: managed ? installPrefix : undefined };
}

// Only installed harnesses are checked, on demand. Concurrent windows share the
// same request. Nothing on the launch or prompt path waits for the registry.
export class HarnessUpdates {
  #cache = new Map();
  async #latest(key, refresh) {
    const previous = this.#cache.get(key);
    if (previous && (previous.pending || (!refresh && previous.until > Date.now()))) return previous.value;
    const url = key === 'agy' ? agyRelease.manifests + '/' + agyRelease.platform + '.json'
      : 'https://registry.npmjs.org/' + key.replace('/', '%2F') + '/latest';
    const item = { pending: true };
    item.value = (async () => {
      const response = await fetch(url, { signal: AbortSignal.timeout(12000) });
      if (!response.ok) throw new Error('HTTP ' + response.status);
      const { version } = await response.json();
      if (!versionPattern.test(version)) throw new Error('Invalid release');
      return version;
    })();
    this.#cache.set(key, item);
    try {
      const version = await item.value;
      item.until = Date.now() + 86_400_000;
      return version;
    } catch (error) {
      this.#cache.delete(key);
      throw error;
    } finally { item.pending = false; }
  }

  async check(row, module, root, env, refresh) {
    const target = targetOf(row, module, root, env);
    if (!target) return { info: { backend: row.id, source: 'external', current: row.version, canUpdate: false } };
    const { current, managed, packages, spec } = target;
    const info = { backend: row.id, current, source: managed ? 'managed' : 'external' };
    let versions;
    try { versions = await Promise.all((packages ?? ['agy']).map(key => this.#latest(key, refresh))); }
    catch { return { info: { ...info, error: 'update-check-failed' } }; }
    const latest = versions[0];
    const available = Boolean(current && versionPattern.test(current) && compareVersions(latest, current) > 0);
    const canUpdate = Boolean(managed || target.standalone || target.destination);
    const result = { info: { ...info, latest, available, canUpdate } };
    if (available && canUpdate) {
      const deps = spec.packages?.map(({ name }, i) => {
        const previous = installedPackage(target.prefix, name);
        return { name, version: previous && compareVersions(previous, versions[i]) > 0 ? previous : versions[i] };
      });
      result.update = { ...target, env, spec: { ...spec, version: latest, packages: deps } };
    }
    return result;
  }

  async plan(row, module, root, env, expected) {
    const result = await this.check(row, module, root, env, false);
    if (result?.info.error) throw new AgentError('update-check-failed', 'Unable to check the upstream release.');
    if (!result?.update || expected !== result.info.latest)
      throw new AgentError('update-unavailable', 'Installation or release changed. Check for updates again.');
    return result.update;
  }
}
