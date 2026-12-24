import { readAgentImage } from '../agents/image-bytes.js';
import { agyUsage } from '../agents/agy-usage.js';
import { homedir, hostname } from 'node:os';
import { readFile, readdir, stat, lstat, writeFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { agentSnapshot } from '../agents/commands.js';

export function ownerActions(hub, tools, gateway, view) {
  let stopHive, invitation,
    closed = false;
  function cancelPairing() {
    if (invitation && gateway.state().pairing?.expires === invitation) gateway.cancel();
    invitation = undefined;
  }
  const stopChanges = view && hub.onChange?.(change => view.send(JSON.stringify({ op: 'host-changed', ...change })));
  view?.once('close', () => {
    stopChanges?.();
    closed = true;
    stopHive?.();
    cancelPairing();
  });
  const home = homedir();
  const path = (s) => (s === '~' ? home : s.startsWith('~/') ? join(home, s.slice(2)) : resolve(home, s));
  const run = async (cmd, args, cwd) =>
    (await promisify(execFile)(cmd, args, { cwd, maxBuffer: 8 * 1024 * 1024 })).stdout;
  const skills = new Set();
  async function perform(m) {
    const cwd = path(m.cwd || '~');
    switch (m.op) {
      case 'info':
        return { hostname: hostname(), home };
      case 'path':
        if (!(await stat(cwd)).isDirectory()) throw Error('Not a directory');
        return cwd;
      case 'dir': {
        const entries = await readdir(cwd, { withFileTypes: true });
        const files = entries.map((e) => ({
          name: e.name,
          path: join(cwd, e.name),
          dir: e.isDirectory(),
          link: e.isSymbolicLink(),
        }));
        return {
          cwd,
          parent: resolve(cwd, '..'),
          files: files.sort((a, b) => Number(b.dir) - Number(a.dir) || a.name.localeCompare(b.name)),
        };
      }
      case 'result-image': {
        const { bytes } = await readAgentImage(hub, m.key, m.imageId);
        return Buffer.from(bytes).toString('base64');
      }
      case 'read': {
        const file = path(m.path);
        const info = await stat(file);
        if (!info.isFile()) throw Error('Not a regular file');
        if (info.size > 8 * 1024 * 1024) throw Error('File exceeds the 8 MiB terminal preview limit');
        const bytes = await readFile(file);
        if (!m.image && bytes.includes(0)) throw Error('Select a text file or use an external viewer');
        return m.image ? bytes.toString('base64') : bytes.toString();
      }
      case 'skill-files': {
        skills.clear();
        for (const root of new Set([cwd, home])) {
          for (const agent of ['.agents', '.codex', '.claude', '.kimi', '.gemini', '.opencode']) {
            const dir = join(root, agent, 'skills');
            const entries = await readdir(dir, { withFileTypes: true }).catch((e) => {
              if (e.code === 'ENOENT') return [];
              throw e;
            });
            for (const entry of entries) {
              if (!entry.isDirectory() || entry.name.startsWith('.')) continue;
              const file = join(dir, entry.name, 'SKILL.md');
              const info = await lstat(file).catch((e) => {
                if (e.code !== 'ENOENT') throw e;
              });
              if (info?.isFile()) skills.add(file);
            }
          }
        }
        return [...skills];
      }
      case 'skill-save': {
        if (!skills.has(m.path) || !(await lstat(m.path)).isFile()) throw Error('Select a skill file again');
        if ((await readFile(m.path, 'utf8')) !== m.original)
          throw Error('Skill changed during editing. Reopen the file.');
        return writeFile(m.path, m.text);
      }
      case 'export':
        return writeFile(path(m.path), m.text, { mode: 0o600, flag: 'wx' });
      case 'git':
        return run(
          'git',
          m.diff ? ['diff', '--no-ext-diff', '--no-color', 'HEAD', '--'] : ['status', '-sb', '--no-renames'],
          cwd,
        );
      case 'shell':
        return run(process.env.SHELL || '/bin/sh', ['-c', m.text], cwd);
    }
  }
  async function measured(m) {
    const start = Date.now();
    let error = true;
    try {
      const result = await perform(m);
      error = false;
      return result;
    } finally {
      const duration = Date.now() - start;
      if (duration >= 30000) hub.notifications?.publish({ group: 'transfers', error, duration,
        agent: 'PUA', event: (m.op === 'shell' ? 'Shell command' : 'File transfer') + (error ? ' failed' : ' completed') });
    }
  }
  return {
    notifications: m => hub.notifications.command(view, m),
    ...Object.fromEntries(
      ['info', 'path', 'dir', 'read', 'result-image', 'skill-files', 'skill-save', 'export', 'git', 'shell'].map(op =>
        [op, ['shell', 'read', 'export'].includes(op) ? measured : perform]),
    ),
    async 'hive-watch'({ active }) {
      stopHive?.();
      stopHive = undefined;
      if (!active) return;
      const snapshot = await hub.hive.snapshot(true);
      if (!closed) stopHive = hub.hive.subscribe(data => view.send(JSON.stringify({ op: 'hive', ...data })));
      return snapshot;
    },
    async devices({ action, link, device, name }) {
      if (action === 'invite') {
        if (gateway.state().pairing) throw Error('Another pairing code is open');
        const { pairing } = await gateway.pair();
        if (!pairing) throw Error('Pairing is unavailable');
        invitation = pairing.expires;
        if (closed) cancelPairing();
        return pairing;
      }
      if (action === 'cancel') cancelPairing();
      if (action === 'join') await gateway.join(link);
      if (action === 'remove') gateway.remove(device);
      if (action === 'rename') gateway.rename(name);
      const state = gateway.state();
      return {
        name: state.name,
        devices: state.devices,
        inviting: !!invitation && state.pairing?.expires === invitation,
      };
    },
    'agy-usage': ({ refresh } = {}) => agyUsage(hub, refresh),
    snapshot: ({ key }) => agentSnapshot(hub, key),
    async runtime({ runtime }) {
      if (!tools) throw Error('Application tools are unavailable on this host');
      try {
        return await tools.request(runtime);
      } catch (e) {
        if (runtime.action?.startsWith('mcp')) hub.notifications?.publish({
          group: 'failure', agent: 'PUA', event: 'MCP operation failed', error: true });
        throw Error(runtimeError(e));
      }
    },
  };
}

export const runtimeError = (e) =>
  /^(mcp-[a-z-]+|connector-operation-failed|invalid-action)$/.test(e.message) ? e.message : 'agent-runtime-failed';
