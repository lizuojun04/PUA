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

export function claudeSdkInstalledVersion(dataRoot) {
  return installedManifest(claudeSdkDir(dataRoot))?.version;
}

export function bundledClaude(dataRoot) {
  const scope = join(claudeSdkDir(dataRoot), 'node_modules', '@anthropic-ai');
  return ['', '-musl']
    .map(libc => join(scope, `claude-agent-sdk-${process.platform}-${process.arch}${libc}`, 'claude'))
    .find(existsSync);
}

export function useInstalledClaudeSdk(module, dataRoot) {
  const dir = claudeSdkDir(dataRoot);
  const manifest = installedManifest(dir);
  const version = manifest?.version;
  if (version === undefined) return false;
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
  const installed = installedManifest(dir);
  const ok = result.code === 0 && !signal?.aborted && installed?.name === PACKAGE &&
    (version === 'latest' ? !!installed.version : installed.version === version);
  if (signal?.aborted) result.tail.push('SDK installation was cancelled.');
  else if (result.code === 0 && !ok) result.tail.push(`Expected ${PACKAGE}@${version} was not installed.`);
  onProgress?.({ stage: ok ? 'complete' : 'failed', manager: result.manager?.name });
  return ok ? { ok: true } : { ok: false, tail: result.tail.slice(-20) };
}
