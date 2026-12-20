import { spawn } from 'node:child_process';
import { homedir } from 'node:os';
import { AgentError } from './errors.js';

// Only quoting, continuations and the selected host's home are interpreted.
// Commands, substitutions and globs never go through a shell.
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

export function launchOptions(backend, raw) {
  if (!raw) return {};
  const launchArgs = parseLaunchArgs(raw);
  // Codex's app-server accepts the root --sandbox flag but only reads
  // sandbox_mode through -c. Keep the flag for CLI validation.
  if (backend === 'codex') {
    const args = [];
    for (let i = 0; i < launchArgs.length; i++) {
      const arg = launchArgs[i];
      args.push(arg);
      if ((arg === '--sandbox' || arg === '-s') && i + 1 < launchArgs.length) {
        const mode = launchArgs[++i];
        args.push(mode, '-c', 'sandbox_mode=' + JSON.stringify(mode));
      } else if (arg.startsWith('--sandbox=')) {
        args.push('-c', 'sandbox_mode=' + JSON.stringify(arg.slice('--sandbox='.length)));
      }
    }
    return { launchArgs: args };
  }
  if (backend !== 'claude') return { launchArgs };
  return {
    configureClaudeSdk: sdk => ({
      ...sdk,
      query: input => sdk.query({
        ...input,
        options: {
          ...input.options,
          spawnClaudeCodeProcess: ({ command, args, cwd, env, signal }) =>
            spawn(command, [...args, ...launchArgs], { cwd, env, signal, stdio: 'pipe', windowsHide: true }),
        },
      }),
    }),
  };
}
