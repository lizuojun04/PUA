import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync as fsExistsSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';

const ALLOWED_POSIX_SHELLS = new Set(['zsh', 'bash', 'fish', 'sh', 'dash']);
const INHERITED_VARS = new Set([
  'PNPM_HOME', 'VOLTA_HOME', 'BUN_INSTALL', 'FNM_DIR', 'NVM_HOME', 'NVM_SYMLINK',
  'SCOOP', 'SCOOP_GLOBAL', 'MISE_DATA_DIR', 'CARGO_HOME', 'DENO_INSTALL',
  'CLAUDE_CONFIG_DIR', 'CODEX_HOME', 'DSH_HOME', 'PI_CODING_AGENT_DIR',
  'CLAUDE_CODE_EXECUTABLE', 'CODEX_EXECUTABLE',
]);
const VOLATILE_SHELL_KEYS = new Set([
  'PWD', 'OLDPWD', 'SHLVL', '_', 'PUA_ENV_MARK', 'PUA_SHELL_PROBE',
]);
const SHELL_MAX_STDOUT = 256 * 1024;
const SHELL_TIMEOUT_MS = 5_000;
const POSIX_TTL_MS = 60_000;

export function splitPathEnv(value, platform = process.platform) {
  if (typeof value !== 'string' || !value) return [];
  const sep = ':';
  const result = [];
  for (const raw of value.split(sep)) {
    let entry = raw.trim();
    if ((entry.startsWith('"') && entry.endsWith('"')) || (entry.startsWith("'") && entry.endsWith("'"))) {
      entry = entry.slice(1, -1).trim();
    }
    if (entry) result.push(entry);
  }
  return result;
}

export const pathKeyOf = () => 'PATH';

export function dedupePathEntries(entries, platform = process.platform) {
  const seen = new Set();
  const kept = [];
  for (const raw of entries) {
    if (typeof raw !== 'string') continue;
    let entry = raw.trim();
    if ((entry.startsWith('"') && entry.endsWith('"')) || (entry.startsWith("'") && entry.endsWith("'"))) {
      entry = entry.slice(1, -1).trim();
    }
    if (!entry) continue;
    const key = entry.length > 1 ? entry.replace(/\/+$/, '') : entry;
    if (seen.has(key)) continue;
    seen.add(key);
    kept.push(entry);
  }
  return kept;
}

export function normalizeEnv(baseEnv = {}, overrides = {}, platform = process.platform) {
  const result = {};
  const assign = (key, value) => {
    if (value === undefined) {
      delete result[key];
    } else {
      result[key] = String(value);
    }
  };
  for (const [key, value] of Object.entries(baseEnv ?? {})) {
    if (value !== undefined) assign(key, value);
  }
  for (const [key, value] of Object.entries(overrides ?? {})) {
    assign(key, value);
  }
  return result;
}

export function injectNodeDir(env, execPath = process.execPath, platform = process.platform) {
  const nodeDir = execPath ? dirname(execPath) : '';
  if (!nodeDir) return normalizeEnv(env, {}, platform);
  const sep = ':';
  const normalized = normalizeEnv(env, {}, platform);
  const key = pathKeyOf(normalized, platform);
  const current = splitPathEnv(normalized[key] ?? '', platform);
  const merged = dedupePathEntries([...current, nodeDir], platform);
  normalized[key] = merged.join(sep);
  return normalized;
}

function getCaseInsensitive(env, upperName) {
  for (const [key, value] of Object.entries(env ?? {})) {
    if (key.toUpperCase() === upperName && typeof value === 'string' && value !== '') return value;
  }
  return undefined;
}

function shellSingleQuote(value) {
  return `'${String(value).replace(/'/g, "'\\''")}'`;
}

function probePosixShell(shell, args, { env, cwd, mark, spawnImpl = spawn, timeoutMs = SHELL_TIMEOUT_MS }) {
  return new Promise(resolve => {
    let child;
    try {
      child = spawnImpl(shell, args, {
        cwd,
        env: { ...env, PUA_ENV_MARK: mark, PUA_SHELL_PROBE: '1' },
        stdio: ['ignore', 'pipe', 'ignore'],
        detached: true,
      });
    } catch {
      return resolve(undefined);
    }
    let text = '';
    let bytes = 0;
    let settled = false;
    const finish = result => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve(result);
    };
    const killGroup = () => {
      if (!child.pid) return;
      try { process.kill(-child.pid, 'SIGKILL'); } catch {
        try { child.kill('SIGKILL'); } catch {  }
      }
    };
    const timer = setTimeout(() => {
      killGroup();
      finish(undefined);
    }, timeoutMs);
    timer.unref?.();
    child.stdout?.on('data', chunk => {
      const piece = Buffer.isBuffer(chunk) ? chunk : Buffer.from(String(chunk));
      if (bytes >= SHELL_MAX_STDOUT) return;
      const room = SHELL_MAX_STDOUT - bytes;
      text += piece.subarray(0, room).toString('utf8');
      bytes += Math.min(piece.length, room);
    });
    child.once('error', () => finish(undefined));
    child.once('close', () => {
      const parts = text.split(mark);
      if (parts.length < 3) return finish(undefined);
      const rawJson = parts[parts.length - 2];
      try {
        const parsed = JSON.parse(rawJson);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return finish(undefined);
        const clean = {};
        for (const [key, value] of Object.entries(parsed)) {
          if (VOLATILE_SHELL_KEYS.has(key) || typeof value !== 'string') continue;
          clean[key] = value;
        }
        finish(clean);
      } catch {
        finish(undefined);
      }
    });
  });
}

export async function readPosixLoginShellEnv({
  baseEnv = process.env,
  home = homedir(),
  execPath = process.execPath,
  platform = process.platform,
  spawnImpl = spawn,
  timeoutMs = SHELL_TIMEOUT_MS,
} = {}) {
  const rawShell = typeof baseEnv.SHELL === 'string' ? baseEnv.SHELL.trim() : '';
  const name = rawShell ? basename(rawShell).toLowerCase() : '';
  const shell = ALLOWED_POSIX_SHELLS.has(name) ? rawShell : '/bin/sh';
  const shellName = basename(shell).toLowerCase();
  const mark = `__dsh_go_env_${randomBytes(6).toString('hex')}__`;
  const script = `${shellSingleQuote(execPath)} -e 'const {PUA_ENV_MARK:m,...env}=process.env;process.stdout.write(m+JSON.stringify(env)+m)'`;

  const attempts = (shellName === 'zsh' || shellName === 'bash')
    ? [['-i', '-l', '-c', script], ['-l', '-c', script]]
    : shellName === 'fish'
      ? [['-l', '-c', script]]
      : [['-l', '-c', script], ['-c', script]];

  for (const args of attempts) {
    const probed = await probePosixShell(shell, args, { env: baseEnv, cwd: home, mark, spawnImpl, timeoutMs });
    if (probed && Object.keys(probed).length > 0) return probed;
  }
  return undefined;
}

export async function resolveCliEnvironment({
  baseEnv = process.env,
  platform = process.platform,
  home = homedir(),
  execPath = process.execPath,
  spawnImpl = spawn,
  existsSync = fsExistsSync,
} = {}) {
  const sep = ':';
  const normalizedBase = normalizeEnv(baseEnv, {}, platform);
  const pathKey = pathKeyOf(normalizedBase, platform);
  const basePathEntries = splitPathEnv(normalizedBase[pathKey] ?? '', platform);
  const nodeDir = execPath ? dirname(execPath) : '';

  const noProbe = getCaseInsensitive(normalizedBase, 'PUA_NO_HOST_ENV_PROBE')?.trim().toLowerCase();
  if (noProbe === '1' || noProbe === 'true') {
    const env = injectNodeDir(normalizedBase, execPath, platform);
    const pKey = pathKeyOf(env, platform);
    return {
      env,
      delta: { [pKey]: env[pKey] },
      loginPath: basePathEntries.join(sep),
      refreshedAt: Date.now(),
    };
  }

  const probed = await readPosixLoginShellEnv({ baseEnv: normalizedBase, home, execPath, platform, spawnImpl });
  if (!probed) {
    const env = injectNodeDir(normalizedBase, execPath, platform);
    return {
      env,
      delta: { PATH: env.PATH },
      loginPath: basePathEntries.join(sep),
      refreshedAt: Date.now(),
    };
  }
  const merged = { ...probed, ...normalizedBase };
  const shellEntries = splitPathEnv(probed.PATH ?? '', platform);
  const mergedPath = dedupePathEntries([...shellEntries, ...basePathEntries, nodeDir], platform);
  merged.PATH = mergedPath.join(sep);
  const extraVars = {};
  const proxyKeys = Object.keys(probed).filter(key => /^(http|https|all|no)_proxy$/i.test(key));
  for (const key of [...INHERITED_VARS, ...proxyKeys]) {
    if (!Object.hasOwn(normalizedBase, key) && typeof probed[key] === 'string' && probed[key]) {
      extraVars[key] = probed[key];
    }
  }
  return {
    env: merged,
    delta: { ...extraVars, PATH: merged.PATH },
    loginPath: shellEntries.length > 0 ? dedupePathEntries(shellEntries, platform).join(sep) : basePathEntries.join(sep),
    refreshedAt: Date.now(),
  };
}

export class CliEnvironmentManager {
  #platform;
  #home;
  #execPath;
  #ttlMs;
  #spawnImpl;
  #existsSync;
  #cached;
  #pending;
  #generation = 0;

  constructor({
    platform = process.platform,
    home,
    execPath = process.execPath,
    ttlMs,
    spawnImpl = spawn,
    existsSync = fsExistsSync,
  } = {}) {
    this.#platform = platform;
    this.#home = home;
    this.#execPath = execPath;
    this.#ttlMs = ttlMs ?? POSIX_TTL_MS;
    this.#spawnImpl = spawnImpl;
    this.#existsSync = existsSync;
  }

  invalidate() {
    this.#cached = undefined;
    this.#pending = undefined;
    this.#generation += 1;
  }

  get lastResolvedAt() {
    return this.#cached?.at ?? 0;
  }

  cachedEnv(baseEnv = process.env) {
    const basePath = baseEnv[pathKeyOf(baseEnv, this.#platform)] ?? '';
    if (this.#cached && this.#cached.basePath === basePath) {
      return normalizeEnv(this.#cached.result.env, {}, this.#platform);
    }
    return injectNodeDir(normalizeEnv(baseEnv, {}, this.#platform), this.#execPath, this.#platform);
  }

  cachedDelta(baseEnv = process.env) {
    const basePath = baseEnv[pathKeyOf(baseEnv, this.#platform)] ?? '';
    if (this.#cached && this.#cached.basePath === basePath && this.#cached.result.delta) {
      return { ...this.#cached.result.delta };
    }
    return {};
  }

  async resolve({ baseEnv = process.env, refresh = false, raw = false } = {}) {
    const basePath = baseEnv[pathKeyOf(baseEnv, this.#platform)] ?? '';
    if (!refresh && this.#cached && this.#cached.basePath === basePath
      && Date.now() - this.#cached.at < this.#ttlMs) {
      return this.#cached.result;
    }
    if (!refresh && this.#pending && this.#pending.basePath === basePath) {
      return this.#pending.promise;
    }
    if (refresh) this.#generation += 1;
    const gen = this.#generation;
    const home = this.#home ?? (baseEnv.HOME || homedir());
    const promise = resolveCliEnvironment({
      baseEnv,
      platform: this.#platform,
      home,
      execPath: this.#execPath,
      spawnImpl: this.#spawnImpl,
      existsSync: this.#existsSync,
    }).then(result => {
      if (!raw && this.networkEnv) {
        for (const target of [result.env, result.delta]) {
          for (const key of Object.keys(target))
            if (/^(?:(http|https|all|no)_proxy|node_use_env_proxy)$/i.test(key)) delete target[key];
          Object.assign(target, this.networkEnv);
        }
      }
      if (!raw && this.#generation === gen) {
        this.#cached = { at: Date.now(), basePath, result };
      }
      return result;
    }).finally(() => {
      if (this.#pending?.promise === promise) this.#pending = undefined;
    });
    this.#pending = { basePath, promise };
    return promise;
  }
}

export function fallbackLocateExecutable(command, { env = process.env, executableOverride, platform = process.platform, existsSync = fsExistsSync } = {}) {
  const target = (typeof executableOverride === 'string' && executableOverride.trim()) ? executableOverride : command;
  if (!target || typeof target !== 'string') return undefined;
  const cleaned = target.trim().replace(/^"(.*)"$/, '$1');
  if (!cleaned) return undefined;
  if (cleaned.includes('/')) {
    if (existsSync(cleaned)) return { executablePath: cleaned, source: executableOverride ? 'override' : 'path', offPath: false };
    return undefined;
  }
  if (executableOverride) return undefined;
  for (const dir of splitPathEnv(env.PATH)) {
    const file = join(dir, cleaned);
    if (existsSync(file)) return { executablePath: file, source: 'path', offPath: false };
  }
  return undefined;
}
