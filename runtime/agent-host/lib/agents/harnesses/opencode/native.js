import { createHash, randomBytes } from 'node:crypto';
import { chmod, mkdir, readdir, rm } from 'node:fs/promises';
import { connect, createServer } from 'node:net';
import { join } from 'node:path';
import { once } from 'node:events';
import { openCodeService } from './service.js';

async function openCodeEndpoint(root, session) {
  const dir = join(root, 'native');
  const names = await readdir(dir).catch(() => []);
  const live = (await Promise.all(names.filter(name => /^opencode-[a-f0-9]+\.sock$/.test(name)).map(async name => {
    try {
      let data = '';
      for await (const chunk of connect(join(dir, name))) data += chunk;
      if (data) return JSON.parse(data);
    } catch {  }
  }))).filter(Boolean);
  const target = live.find(row => row.sessions.includes(session)) ??
    live.find(row => row.workspace === process.cwd());
  if (!target) throw new Error('Open an official OpenCode chat in PUA in this workspace first.');
  return target;
}

export async function openCodeListener(root, workspace = process.cwd(), sessions = () => []) {
  const dir = join(root, 'native');
  await mkdir(dir, { recursive: true, mode: 0o700 });
  await chmod(dir, 0o700);
  const suffix = '-' + createHash('sha256').update(workspace).digest('hex').slice(0, 16);
  const path = join(dir, 'opencode' + suffix + '.sock');
  await rm(path, { force: true });
  const endpoint = await openCodeEndpointOptions();
  const { url, port, password, service } = endpoint;
  const server = createServer(async socket => {
    socket.on('error', () => {});
    try {
      const response = await fetch(url + '/session', { signal: AbortSignal.timeout(3000), redirect: 'error' });
      await response.body?.cancel();
      if (response.status === 401) return socket.end(JSON.stringify({ port, password, workspace, sessions: sessions() }));
    } catch {  }
    socket.end();
  });
  server.listen(path);
  await once(server, 'listening');
  return { ...endpoint, close() { service.close(); server.close(); } };
}

export async function openCodeEndpointOptions() {
  const probe = createServer();
  probe.listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  const password = randomBytes(32).toString('base64url');
  const authorization = 'Basic ' + Buffer.from('opencode:' + password).toString('base64');
  const url = 'http://127.0.0.1:' + port;
  const service = openCodeService(url, authorization);
  return {
    service, url, port, password,
    launch(launch) {
      return {
        ...launch, args: [...(launch.args ?? ['acp']), '--hostname', '127.0.0.1', '--port', String(port)],
        env: { ...launch.env, OPENCODE_SERVER_USERNAME: 'opencode', OPENCODE_SERVER_PASSWORD: password },
      };
    },
    async idle() {
      try {
        const res = await fetch(url + '/session/status', {
          headers: { authorization }, signal: AbortSignal.timeout(3000), redirect: 'error',
        });
        return res.ok && Object.values(await res.json()).every(status => status.type === 'idle');
      } catch { return false; }
    },
  };
}

export async function native({ name, session, root, env }) {
  let args;
  const { port, password } = await openCodeEndpoint(root, session);
  env.OPENCODE_SERVER_USERNAME = 'opencode';
  env.OPENCODE_SERVER_PASSWORD = password;
  args = ['attach', 'http://127.0.0.1:' + port, ...session ? ['--session', session] : []];

  return { args, env };
}
