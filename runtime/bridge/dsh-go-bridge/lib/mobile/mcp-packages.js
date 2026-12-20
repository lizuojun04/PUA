import { fileURLToPath } from 'node:url';
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdir, mkdtemp, readFile, realpath, rename, rm } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { managerCommand, runManager } from '../agents/package-install.js';

const py = '/opt/dsh-go/dsh-go-bridge/lib/mobile/pypi_mcp.py';
const npmArgs = ['exec', '--yes', '--ignore-scripts', '--'];
const npmName = /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/;
const pyName = /^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/;
const release = /^[0-9][0-9a-zA-Z.+_-]*$/;

function valid(kind, name, version) {
  return typeof name === 'string' && (kind === 'npm' ? npmName : pyName).test(name)
    && typeof version === 'string' && release.test(version);
}

// Keep the editable, portable launch command in the catalog. Only the broker
// resolves the executable in its own package store.
export function packageOf(settings) {
  const { command, args = [] } = settings ?? {};
  if (command === 'npm' && npmArgs.every((v, i) => args[i] === v)) {
    const spec = args[4];
    if (typeof spec !== 'string') return;
    const at = spec.lastIndexOf('@'), name = spec.slice(0, at), version = spec.slice(at + 1);
    if (at > 0 && valid('npm', name, version)) return { kind: 'npm', name, version, args: args.slice(5) };
  }
  if (command === 'python3' && args[0] === '-I' && args[1] === py && valid('pypi', args[2], args[3])) {
    return { kind: 'pypi', name: args[2], version: args[3], args: args.slice(4) };
  }
}

export async function packageSettings({ kind, name, version, args = [] }, signal) {
  if (!['npm','pypi'].includes(kind) || !Array.isArray(args) || !args.every(s => typeof s === 'string') ||
      !valid(kind, name, version ?? '0')) throw new Error('mcp-invalid');
  if (!version) {
    const url = kind === 'npm' ? 'https://registry.npmjs.org/' + encodeURIComponent(name) + '/latest'
      : 'https://pypi.org/pypi/' + name + '/json';
    const response = await fetch(url, { signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]) });
    if (!response.ok) throw new Error('mcp-package');
    const body = await response.json();
    version = kind === 'npm' ? body.version : body.info.version;
    if (!valid(kind, name, version)) throw new Error('mcp-package');
  }
  return { transport: 'stdio', startupTimeoutMs: 120000, ...(kind === 'npm'
    ? { command: 'npm', args: [...npmArgs, name + '@' + version, ...args] }
    : { command: 'python3', args: ['-I', py, name, version, ...args] }) };
}

function root(dir, pkg) {
  return pkg.kind === 'npm' ? join(dir, 'mcp-packages', createHash('sha256').update(pkg.name + '@' + pkg.version).digest('hex'))
    : join(homedir(), '.cache', 'dsh-go', 'mcp', pkg.name, pkg.version);
}

async function binary(folder, pkg) {
  const base = join(folder, 'node_modules', pkg.name);
  const { bin, version, name } = JSON.parse(await readFile(join(base, 'package.json'), 'utf8'));
  const path = typeof bin === 'string' ? bin : bin?.[name.split('/').at(-1)] ??
    (bin && new Set(Object.values(bin)).size === 1 ? Object.values(bin)[0] : null);
  if (!path || name !== pkg.name || version !== pkg.version) throw new Error('mcp-package');
  const file = await realpath(join(base, path));
  if (!file.startsWith(await realpath(base) + '/')) throw new Error('mcp-package');
  return file;
}

export async function preparePackage(dir, pkg, signal) {
  const folder = root(dir, pkg);
  if (pkg.kind === 'pypi') {
    await promisify(execFile)('python3', ['-I', fileURLToPath(new URL('./pypi_mcp.py', import.meta.url)), pkg.name, pkg.version], {
      signal, env: { ...process.env, DSH_GO_PREPARE_MCP: '1' },
    });
    return;
  }
  try { return await binary(folder, pkg); }
  catch (error) { if (error.code !== 'ENOENT') throw error; }
  await mkdir(join(dir, 'mcp-packages'), { recursive: true, mode: 0o700 });
  const stage = await mkdtemp(folder + '.');
  try {
    const result = await runManager(managerCommand('npm'), ['install','--prefix',stage,'--no-save','--ignore-scripts',
      '--no-audit','--no-fund','--legacy-peer-deps','--fetch-retries=1',pkg.name + '@' + pkg.version], { cwd: stage, signal });
    if (result.code !== 0) throw new Error('mcp-package');
    await binary(stage, pkg);
    await rename(stage, folder);
    return await binary(folder, pkg);
  } finally { await rm(stage, { recursive: true, force: true }); }
}

export async function launchSettings(dir, settings) {
  const pkg = packageOf(settings);
  if (pkg?.kind === 'pypi') {
    const args = ['-I', fileURLToPath(new URL('./pypi_mcp.py', import.meta.url)), ...settings.args.slice(2)];
    // Existing installs also use this runner. The package defaults to HTTP,
    // which never answers the initialization request on stdin.
    if (pkg.name === 'xiaohongshu-mcp-server' && !pkg.args.some(arg => /^--transport(?:=|$)/.test(arg))) {
      args.push('--transport', 'stdio');
    }
    return { ...settings, args };
  }
  if (pkg?.kind !== 'npm') return settings;
  const command = await preparePackage(dir, pkg, AbortSignal.timeout(settings.startupTimeoutMs ?? 120000));
  return { ...settings, command, args: pkg.args };
}

export async function removePackage(dir, pkg, rows) {
  const folder = root(dir, pkg);
  if (rows.some(row => {
    const other = packageOf(row.settings);
    return other && root(dir, other) === folder;
  })) return;
  await rm(folder, { recursive: true, force: true });
}
