import { accessSync, constants, realpathSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { stripVTControlCharacters } from 'node:util';
import { pathKeyOf, splitPathEnv } from './cli-env.js';
import { AgentError } from './errors.js';
import { cleanAgentDiagnostic } from './diagnostics.js';

const LOGIN_TIMEOUT_MS = 15 * 60_000;
const MAX_OUTPUT = 64 * 1024;
const STOP_GRACE_MS = 1000;
const outputTail = output => output.split(/\r?\n/).map(cleanAgentDiagnostic)
  .filter(line => line.trim()).slice(-20);

function stopOnAbort(child, signal, timeoutMs) {
  let killTimer, closed = false, stopped = false, finish;
  const done = new Promise(resolve => { finish = resolve; });
  const terminate = name => {
    if (!child.pid) return;
    try {
      process.kill(-child.pid, name);
    } catch (error) { if (error.code !== 'ESRCH') child.emit('error', error); }
  };
  const groupAlive = () => {
    try { process.kill(-child.pid, 0); return true; }
    catch (error) { return error.code !== 'ESRCH'; }
  };
  const stop = () => {
    if (stopped) return;
    stopped = true;
    terminate('SIGTERM');
    killTimer = setTimeout(() => {
      killTimer = undefined;
      terminate('SIGKILL');
      if (closed) finish();
    }, STOP_GRACE_MS);
    killTimer.unref?.();
  };
  const timeout = setTimeout(stop, timeoutMs);
  timeout.unref?.();
  child.once('close', () => {
    closed = true;
    clearTimeout(timeout);
    signal.removeEventListener('abort', stop);
    if (killTimer && child.pid && groupAlive()) { killTimer.ref?.(); return; }
    clearTimeout(killTimer);
    finish();
  });
  if (signal.aborted) stop();
  else signal.addEventListener('abort', stop, { once: true });
  return { stop, done, get stopped() { return stopped; } };
}

function launchableFromFile(file) {
  try {
    if (!statSync(file).isFile()) return undefined;
    accessSync(file, constants.X_OK);
    const target = realpathSync(file);
    return /\.[cm]?js$/i.test(target) ? [process.execPath, target] : [file];
  } catch {
    return undefined;
  }
}

function hostCommand(name, label, { overridePath, env, locateExecutable } = {}) {
  if (overridePath) {
    const resolved = launchableFromFile(overridePath);
    if (resolved) return resolved;
    throw new AgentError('not-installed', `configured ${label} executable was not found: ${overridePath}`);
  }
  const effectiveEnv = env ?? process.env;
  const rawPath = effectiveEnv[pathKeyOf(effectiveEnv)] ?? '';
  if (rawPath !== '' && typeof locateExecutable === 'function') {
    try {
      const found = locateExecutable(name, { env: effectiveEnv });
      for (const candidate of [found?.shimTarget, found?.executablePath]) {
        if (!candidate) continue;
        const resolved = launchableFromFile(candidate);
        if (resolved) return resolved;
      }
    } catch {  }
  }
  for (const directory of splitPathEnv(rawPath)) {
    const resolved = launchableFromFile(join(directory, name));
    if (resolved) return resolved;
  }
  throw new AgentError('not-installed', `install ${label} on this host before signing in`);
}

const linkChallenge = hosts => output => {
  const url = /(https?:\/\/\S+)[ \t]*\r?\n/.exec(stripVTControlCharacters(output))?.[1];
  if (url === undefined) return undefined;
  return url.startsWith('https://') && URL.canParse(url) && hosts.includes(new URL(url).hostname) ? { url, input: 'code' } : null;
};

const unfinished = job => job?.state === 'starting' || job?.state === 'waiting';

export { LOGIN_TIMEOUT_MS, STOP_GRACE_MS, MAX_OUTPUT, linkChallenge, outputTail, stopOnAbort, launchableFromFile, hostCommand, unfinished };
