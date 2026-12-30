import { adapterPolicy } from './harness-policy.js';
import { homedir } from 'node:os';
import { AgentError } from './errors.js';

export function parseLaunchArgs(raw, home = homedir()) {
  if (typeof raw !== 'string' || raw.includes('\0')) throw new AgentError('bad-request', 'Invalid launch arguments');
  const args = [];
  const text = raw.replaceAll('\r\n', '\n');
  let word = '', quoted = '', started = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i], next = text[i + 1];
    if (quoted && ch === quoted) { quoted = ''; continue; }
    if (!quoted && /\s/.test(ch)) {
      if (started) args.push(word);
      word = '';
      started = false;
      continue;
    }
    if (quoted !== "'" && ch === '\\') {
      if (next === undefined) throw new AgentError('bad-request', 'Incomplete escape in launch arguments');
      if (next === '\n') { i++; continue; }
      if (/[\\$"]/.test(next) || (!quoted && /['\s]/.test(next))) {
        word += next;
        started = true;
        i++;
        continue;
      }
    }
    if (!quoted && (ch === '"' || ch === "'")) quoted = ch;
    else if (ch === '$' && quoted !== "'" && /^\$(?:HOME\b|\{HOME\})/.test(text.slice(i))) {
      word += home;
      i += next === '{' ? 6 : 4;
    } else if (ch === '~' && !started && (!next || /[\s/]/.test(next))) word += home;
    else word += ch;
    started = true;
  }
  if (quoted) throw new AgentError('bad-request', 'Unclosed quote in launch arguments');
  if (started) args.push(word);
  return args;
}

export function normalizeArgs(value) {
  parseLaunchArgs(value);
  return value.trim() ? value : null;
}

export function launchOptions(backend, raw, policy = adapterPolicy(backend), mode) {
  let launchArgs = raw ? parseLaunchArgs(raw) : [];
  if (mode && policy.fullAccess?.launch) launchArgs = policy.fullAccess.launch(launchArgs, mode === 'full-access');
  if (!launchArgs.length) return {};
  return policy.launchOptions?.(launchArgs) ?? { launchArgs };
}
