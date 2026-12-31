import { managedPrefix } from './managed-prefix.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { installPackages } from './package-install.js';
import { bundledPlugins } from './harness-plugins.js';

export const distributionOf = id => bundledPlugins.get(id)?.services.distribution;
export function installationOf(id, module) {
  const spec = bundledPlugins.get(id)?.install ?? module?.installs?.get(id);
  if (!spec || (spec.managedOnly && !managedPrefix)) return;
  const driver = distributionOf(id);
  if (driver?.spec) return driver.spec(spec,module);
  const {kind, packages} = spec;
  return {kind, version: packages[0].version, packages};
}

function latestInstallation(spec) {
  const packages = spec.packages?.map(({ name }) => ({ name, version: 'latest' }));
  return { ...spec, version: 'latest', packages };
}

async function verifyUntilStopped(verify, signal) {
  if (signal.aborted) return { installed: false };
  let stop;
  const stopped = new Promise(resolve => { stop = () => resolve({ installed: false }); });
  signal.addEventListener('abort', stop, { once: true });
  try { return await Promise.race([verify(), stopped]); }
  finally { signal.removeEventListener('abort', stop); }
}

export async function installAgent(id, module, dataRoot, { signal: shutdown, installTimeoutMs = 10 * 60_000, onProgress, verify, update }) {
  const deadline = AbortSignal.timeout(installTimeoutMs);
  const signal = shutdown ? AbortSignal.any([shutdown, deadline]) : deadline;
  const spec = update?.spec ?? latestInstallation(installationOf(id, module));
  const driver = distributionOf(id);
  const run = update?.standalone ? driver?.standalone : driver?.run;
  const context = { signal, onProgress, spec, update, dataRoot, verify: () => verifyUntilStopped(verify, signal) };
  if (run) return run(context);
  const manager = driver?.manager ?? 'npm';
  try {
    const result = driver?.install ? await driver.install(context)
      : await installPackages(spec.packages, { global: true, prefix: update?.prefix ?? managedPrefix, signal, onProgress });
    let ok = result.code === 0 && !signal.aborted;
    if (ok) {
      const detected = await verifyUntilStopped(verify, signal);
      ok = detected.installed;
      if (ok && update && detected.version && detected.version !== spec.version && !bundledPlugins.get(id)?.policy?.skipVersionProbe) {
        ok = false;
        result.tail.push('Expected ' + spec.version + ', found ' + detected.version);
      }
      if (!detected.installed && !signal.aborted) result.tail.push(cleanAgentDiagnostic(detected.hint ?? 'The installed command was not found on this host.'));
    }
    if (signal.aborted) {
      ok = false;
      result.tail.push(signal.reason?.name === 'TimeoutError' ? 'Agent installation timed out.' : 'Agent installation was cancelled.');
    }
    onProgress?.({ stage: ok ? 'complete' : 'failed', manager });
    return ok ? { ok: true } : { ok: false, tail: result.tail.slice(-20) };
  } catch (error) {
    onProgress?.({ stage: 'failed', manager });
    return { ok: false, tail: [cleanAgentDiagnostic(error.message)] };
  }
}
