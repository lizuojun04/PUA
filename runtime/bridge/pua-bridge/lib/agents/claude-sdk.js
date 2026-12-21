// The Claude Agent SDK is not bundled (it ships the Claude Code runtime and
// weighs far more than everything else here): it is installed on the host the
// first time someone picks Claude Code, into the bridge's own data directory,
// and the bundled backend is pointed at it.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { installPackages } from './package-install.js';

const PACKAGE = '@anthropic-ai/claude-agent-sdk';

export function claudeSdkDir(dataRoot) {
  return join(dataRoot, 'claude-sdk');
}

function installedManifest(dir) {
  try {
    return JSON.parse(readFileSync(join(dir, 'node_modules', PACKAGE, 'package.json'), 'utf8'));
  } catch {
    return undefined;
  }
}

/** Synchronous version of the host-installed Claude Agent SDK, or undefined when missing. */
export function claudeSdkInstalledVersion(dataRoot) {
  return installedManifest(claudeSdkDir(dataRoot))?.version;
}

/** The Claude Code runtime an installed SDK carries for this platform; it signs in a host that has no `claude` of its own. */
export function bundledClaude(dataRoot) {
  const scope = join(claudeSdkDir(dataRoot), 'node_modules', '@anthropic-ai');
  return ['', '-musl']
    .map(libc => join(scope, `claude-agent-sdk-${process.platform}-${process.arch}${libc}`, process.platform === 'win32' ? 'claude.exe' : 'claude'))
    .find(existsSync);
}

/** Point the bundled backend at an installed SDK; false when none is installed. */
export function useInstalledClaudeSdk(module, dataRoot) {
  const dir = claudeSdkDir(dataRoot);
  const manifest = installedManifest(dir);
  const version = manifest?.version;
  if (version === undefined) return false;
  // A query on a re-exporting shim leaves its SDK import cached. Bind the
  // version to the implementation URL itself, including import-only exports.
  const spec = manifest.exports?.['.'] ?? manifest.exports;
  const entry = typeof spec === 'string' ? spec : spec?.import?.default ?? spec?.import ?? spec?.default;
  const url = pathToFileURL(join(dir, 'node_modules', PACKAGE, entry ?? manifest.main ?? 'index.js'));
  url.searchParams.set('version', version);
  module.useClaudeSdkModule(url.href, version);
  return true;
}

export async function installClaudeSdk(dataRoot, version, { signal, onProgress } = {}) {
  const dir = claudeSdkDir(dataRoot);
  mkdirSync(dir, { recursive: true });
  if (!existsSync(join(dir, 'package.json'))) writeFileSync(join(dir, 'package.json'), '{"private":true}\n');
  const result = await installPackages([{ name: PACKAGE, version }], { directory: dir, signal, onProgress });
  const ok = result.code === 0 && !signal?.aborted && installedManifest(dir)?.version === version;
  if (signal?.aborted) result.tail.push('SDK installation was cancelled.');
  else if (result.code === 0 && !ok) result.tail.push(`Expected ${PACKAGE}@${version} was not installed.`);
  onProgress?.({ stage: ok ? 'complete' : 'failed', manager: result.manager?.name });
  return ok ? { ok: true } : { ok: false, tail: result.tail.slice(-20) };
}
