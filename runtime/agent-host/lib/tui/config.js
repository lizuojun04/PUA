import { homedir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, writeFileSync, readdirSync, rmSync } from 'node:fs';
import { promisify } from 'node:util';
import { execFile } from 'node:child_process';

export const exec = promisify(execFile);
export const root = join(homedir(), '.pua', 'config', 'tui');
const file = (name) => join(root, encodeURIComponent(name) + '.json');
export function read(name, fallback = {}) {
  try {
    return JSON.parse(readFileSync(file(name), 'utf8'));
  } catch (e) {
    if (e.code === 'ENOENT') return fallback;
    throw e;
  }
}
export function save(name, value) {
  mkdirSync(root, { recursive: true, mode: 0o700 });
  const tmp = file(name) + randomUUID();
  writeFileSync(tmp, JSON.stringify(value), { mode: 0o600 });
  renameSync(tmp, file(name));
}
export function update(name, patch) {
  save(name, { ...read(name), ...patch });
}
export function forget(name) {
  rmSync(file(name), { force: true });
}
export function names(prefix) {
  let files;
  try {
    files = readdirSync(root);
  } catch (e) {
    if (e.code === 'ENOENT') return [];
    throw e;
  }
  return files
    .filter((f) => f.endsWith('.json'))
    .map((f) => decodeURIComponent(f.slice(0, -5)))
    .filter((n) => n.startsWith(prefix));
}
export const tmux = (...args) => exec('tmux', args).then((res) => res.stdout.trimEnd());
export const pane = process.env.TMUX_PANE;
export const paneFile = (id) => 'pane-' + process.env.TMUX?.split(',')[1] + '-' + id;
export const launcher = process.argv[1];
export function launchArgs(s) {
  const args = [process.execPath, launcher];
  if (s.host) args.push('--host', s.host);
  if (s.session) args.push('attach', '--agent', s.agent, '--session', s.session);
  else if (s.key) args.push('attach', s.key);
  else if (s.agent) args.push('--agent', s.agent);
  if (s.cwd) args.push('--cwd', s.cwd);
  return args;
}

export async function openPane(target, how, source = pane) {
  const args = how === 'window' ? ['new-window'] : ['split-window', how === 'right' ? '-h' : '-v'];
  const destination =
    how === 'window' ? (await tmux('display-message', '-p', '-t', source, '#{session_id}')) + ':' : source;
  return tmux(...args, '-P', '-F', '#{pane_id}', '-t', destination, '--', ...launchArgs(target));
}

export async function saveLayout(name) {
  const layout = await tmux('list-panes', '-s', '-F', '#{window_id} #{pane_id} #{window_layout}');
  const windows = new Map();
  for (const line of layout.split('\n')) {
    const [window, id, geometry] = line.split(' ');
    const state = read(paneFile(id));
    if (!state.target) continue;
    // A command typed at a prompt is a child of the pane's shell.
    try {
      process.kill(state.pid, 0);
    } catch {
      continue;
    }
    if (!windows.has(window)) windows.set(window, { geometry, targets: [] });
    windows.get(window).targets.push(state.target);
  }
  if (!windows.size) throw Error('No PUA panes in this tmux session');
  save('layout-' + name, [...windows.values()]);
}
export async function restore(name = 'default') {
  const windows = read('layout-' + name, []);
  if (!windows.length) throw Error('Save a layout with /layout first');
  if (!pane) throw Error('Run pua restore inside tmux');
  for (const { geometry, targets } of windows) {
    const first = await openPane(targets[0], 'window');
    for (const s of targets.slice(1)) {
      await openPane(s, 'down', first);
      await tmux('select-layout', '-t', first, 'tiled');
    }
    if (targets.length > 1) await tmux('select-layout', '-t', first, geometry);
  }
}
