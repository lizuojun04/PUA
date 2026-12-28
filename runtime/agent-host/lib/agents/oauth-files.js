import { join } from 'node:path';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';

const isRecord = value => typeof value === 'object' && value !== null && !Array.isArray(value);

function resolveHome(env, home) {
  if (home) return home;
  if (env === process.env) return homedir();
  return env.HOME || env.USERPROFILE || homedir();
}

function expandTilde(path, home) {
  if (path === '~') return home;
  if (path?.startsWith('~/')) return join(home, path.slice(2));
  return path;
}

function readJsonQuiet(file, { jsonc = false } = {}) {
  let source;
  try {
    source = readFileSync(file, 'utf8');
  } catch {
    return undefined;
  }
  const text = jsonc
    ? source.replace(/^\uFEFF/, '')
      .replace(/"(?:\\.|[^"\\])*"|\/\/[^\n]*/g, match => (match[0] === '"' ? match : ''))
      .replace(/"(?:\\.|[^"\\])*"|,(\s*[}\]])/g, (match, tail) => tail ?? match)
    : source.replace(/^\uFEFF/, '');
  try {
    const parsed = JSON.parse(text);
    return isRecord(parsed) ? parsed : undefined;
  } catch {
    return undefined;
  }
}

function readTextQuiet(file) {
  try { return readFileSync(file, 'utf8'); } catch { return undefined; }
}

export { resolveHome, expandTilde, isRecord, readJsonQuiet, readTextQuiet };
