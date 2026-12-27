import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { closeSync, existsSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, delimiter, dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const STOPPED = 0, ALREADY_RUNNING = 3, RESTART = 75;
const EARLY_MS = 30_000, STEADY_MS = 10 * 60_000, MAX_WAIT_MS = 5 * 60_000;
const ALLOWED_SHELLS = new Set(['zsh', 'bash', 'fish', 'sh', 'dash']);
const home = dirname(fileURLToPath(import.meta.url));
const stateFile = join(home, 'state.json');
const stopFile = join(home, 'stop');
const readState = () => JSON.parse(readFileSync(stateFile, 'utf8'));

function splitPath(value) {
  return String(value ?? '').split(delimiter).map(part => {
    const trimmed = part.trim();
    return (trimmed.startsWith('"') && trimmed.endsWith('"')) || (trimmed.startsWith("'") && trimmed.endsWith("'"))
      ? trimmed.slice(1, -1).trim()
      : trimmed;
  }).filter(Boolean);
}

function dedupePath(entries) {
  const seen = new Set();
  const kept = [];
  for (const entry of entries) {
    if (!entry) continue;
    const key = entry.length > 1 ? entry.replace(/\/+$/, '') : entry;
    if (seen.has(key)) continue;
    seen.add(key);
    kept.push(entry);
  }
  return kept;
}

function withNodeDir(env) {
  const key = 'PATH';
  const merged = dedupePath([join(dirname(home), 'bin'), dirname(process.execPath), join(homedir(), '.local/bin'), ...splitPath(env[key])]);
  return { ...env, [key]: merged.join(delimiter) };
}

function probeShell(shell, args, mark) {
  return new Promise(resolve => {
    let shellProc;
    try {
      shellProc = spawn(shell, args, {
        cwd: homedir(),
        env: { ...process.env, PUA_ENV_MARK: mark, PUA_SHELL_PROBE: '1' },
        stdio: ['ignore', 'pipe', 'ignore'],
        detached: true,
      });
    } catch { return resolve(undefined); }
    let text = '', bytes = 0, settled = false;
    const done = value => { if (!settled) { settled = true; clearTimeout(timer); resolve(value); } };
    const timer = setTimeout(() => {
      try { process.kill(-shellProc.pid, 'SIGKILL'); } catch {  }
      done(undefined);
    }, 5_000);
    shellProc.stdout?.on('data', chunk => {
      if (bytes >= 256 * 1024) return;
      const room = 256 * 1024 - bytes;
      text += chunk.subarray(0, room).toString('utf8');
      bytes += Math.min(chunk.length, room);
    });
    shellProc.once('error', () => done(undefined));
    shellProc.once('close', () => {
      const parts = text.split(mark);
      if (parts.length < 3) return done(undefined);
      try {
        const { PWD, OLDPWD, SHLVL, _, PUA_ENV_MARK, PUA_SHELL_PROBE, ...env } = JSON.parse(parts[parts.length - 2]);
        done(env);
      } catch { done(undefined); }
    });
  });
}

async function shellEnvironment() {
  const noProbe = Object.entries(process.env)
    .find(([k]) => k.toUpperCase() === 'PUA_NO_HOST_ENV_PROBE')?.[1]?.trim().toLowerCase();
  if (noProbe === '1' || noProbe === 'true') return {};
  const raw = (process.env.SHELL ?? '').trim();
  const shell = raw && ALLOWED_SHELLS.has(basename(raw).toLowerCase()) ? raw : '/bin/sh';
  const shellName = basename(shell).toLowerCase();
  const mark = `__dsh_go_env_${randomBytes(6).toString('hex')}__`;
  const quoted = `'${process.execPath.replace(/'/g, "'\\''")}'`;
  const print = `${quoted} -e 'process.stdout.write(process.env.PUA_ENV_MARK+JSON.stringify(process.env)+process.env.PUA_ENV_MARK)'`;
  const attempts = (shellName === 'zsh' || shellName === 'bash')
    ? [['-i', '-l', '-c', print], ['-l', '-c', print]]
    : shellName === 'fish'
      ? [['-l', '-c', print]]
      : [['-l', '-c', print], ['-c', print]];
  for (const args of attempts) {
    const probed = await probeShell(shell, args, mark);
    if (probed && Object.keys(probed).length > 0) return withNodeDir(probed);
  }
  return {};
}

let child, stopping = false;
for (const signal of ['SIGTERM', 'SIGINT', 'SIGHUP']) {
  process.on(signal, () => { stopping = true; if (child) child.kill('SIGTERM'); else process.exit(0); });
}

function run(version, env) {
  return new Promise(resolve => {
    const log = openSync(join(home, 'last-run.log'), 'w', 0o600);
    const childEnv = withNodeDir({ ...process.env, ...env, PUA_HOST_SUPERVISED: '1', PUA_BUILD: version.hash, PUA_HOST_BUILD: version.hostBuild });
    child = spawn(process.execPath, [join(home, 'versions', version.hash, 'bin', 'pua.js'), 'serve', ...process.argv.slice(2)], {
      env: childEnv, cwd: homedir(), stdio: ['ignore', 'ignore', log],
    });
    closeSync(log);
    child.once('error', () => resolve(1));
    child.once('exit', code => resolve(code ?? 1));
  }).finally(() => { child = undefined; });
}

rmSync(stopFile, { force: true });
const env = await shellEnvironment();
let waits = 0, early = 0, steady = false;
for (;;) {
  const state = readState(), started = Date.now();
  const code = await run(state.current, env);
  if (stopping || code === STOPPED || code === ALREADY_RUNNING) break;
  if (code === RESTART) { waits = early = 0; steady = true; continue; }
  const lasted = Date.now() - started;
  steady ||= lasted > EARLY_MS;
  if (lasted > STEADY_MS) waits = 0;
  early = lasted < EARLY_MS ? early + 1 : 0;
  if (early >= 2 && state.previous) {
    const { previous, ...now } = readState();
    if (now.current.hash === state.current.hash) {
      writeFileSync(`${stateFile}.tmp`, JSON.stringify({ current: previous, failed: state.current.hash }), { mode: 0o600 });
      renameSync(`${stateFile}.tmp`, stateFile);
    }
    waits = early = 0;
    continue;
  }
  if (!steady && early >= 3) process.exit(1);
  await delay(Math.min(MAX_WAIT_MS, 1000 * 2 ** waits++));
  if (existsSync(stopFile)) break;
}
