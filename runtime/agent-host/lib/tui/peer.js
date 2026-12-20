// Runs on the selected computer, including over a non-PTY SSH pipe. Never send
// host.json or put credentials, prompts or working directories in SSH arguments.
export async function peer(send) {
  const { homedir, hostname } = await import('node:os');
  const { readFile, readdir, stat, lstat, writeFile } = await import('node:fs/promises');
  const { resolve, join } = await import('node:path');
  const { execFile } = await import('node:child_process');
  const { promisify } = await import('node:util');
  const { Readable } = await import('node:stream');
  const { createInterface } = await import('node:readline');
  const home = homedir();
  const path = (s) => (s === '~' ? home : s.startsWith('~/') ? join(home, s.slice(2)) : resolve(home, s));
  const run = async (cmd, args, cwd) =>
    (await promisify(execFile)(cmd, args, { cwd, maxBuffer: 8 * 1024 * 1024 })).stdout;
  let watch, catalog;
  const skills = new Set();
  async function perform(m, id) {
    const cwd = path(m.cwd || '~');
    switch (m.op) {
      case 'info':
        return { hostname: hostname(), home, shell: process.cwd() };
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
      case 'disconnect':
        catalog?.close();
        catalog = undefined;
        watch?.abort();
        return;
      case 'detach':
        watch?.abort();
        return;
    }
    const host = JSON.parse(await readFile(join(home, '.pua/agents/host.json'), 'utf8'));
    if (m.op === 'catalog') {
      // Only the agents channel can return the Host's snapshot and then push
      // the refreshed list. A unary sessions request always scans from scratch.
      catalog?.close();
      const ws = new WebSocket(new URL('/dsh-go/v1/agent-backends/channel', host.url), {
        headers: { authorization: 'Bearer ' + host.token },
      });
      catalog = ws;
      return new Promise((resolve, reject) => {
        ws.onopen = () => {
          for (const backend of m.backends)
            ws.send(JSON.stringify({ id: backend, op: 'sessions', backend, cached: true }));
        };
        ws.onmessage = ({ data }) => {
          if (ws !== catalog) return;
          const frame = JSON.parse(data);
          if (frame.op === 'sessions') send({ id, frame });
          else if (frame.id)
            send({ id, frame: { backend: frame.id, sessions: frame.result?.sessions, error: frame.error?.message } });
        };
        ws.onclose = () => (ws === catalog ? reject(Error('Session catalog disconnected')) : resolve());
      });
    }
    const stream = m.op === 'watch';
    const controller = stream ? new AbortController() : undefined;
    const res = await fetch(new URL(m.runtime ? '/runtime' : '/pua/cli', host.url), {
      method: 'POST',
      signal: controller?.signal,
      redirect: 'error',
      headers: { authorization: 'Bearer ' + host.token },
      body: JSON.stringify(m.runtime || m),
    });
    if (!res.ok) {
      const { error } = await res.json();
      throw Error(error?.message || error || res.statusText);
    }
    if (!stream) return res.json();
    watch?.abort();
    watch = controller;
    try {
      for await (const line of createInterface({ input: Readable.fromWeb(res.body) })) {
        await send({ id, frame: JSON.parse(line) });
      }
    } catch (e) {
      if (!controller.signal.aborted) throw e;
    }
  }
  return async ({ id, message }) => {
    try {
      await send({ id, value: await perform(message, id) });
    } catch (e) {
      await send({ id, error: e.message });
    }
  };
}

export async function remotePeer() {
  const { createInterface } = await import('node:readline');
  const { once } = await import('node:events');
  const receive = await peer(async (result) => {
    if (!process.stdout.write(JSON.stringify(result) + '\n')) await once(process.stdout, 'drain');
  });
  const input = createInterface({ input: process.stdin });
  input.on('line', (line) => receive(JSON.parse(line)));
  input.on('close', () => process.exit());
}
