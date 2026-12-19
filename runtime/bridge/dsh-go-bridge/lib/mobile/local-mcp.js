// An HTTP URL is not a launch command. Only an owner-confirmed profile can
// start a local process. All sessions share that process, not their MCP clients.
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { access, constants, stat } from 'node:fs/promises';
import { createConnection } from 'node:net';
import { homedir } from 'node:os';
import { dirname, isAbsolute, join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { AgentError } from '../agents/errors.js';

const failure = code => new AgentError(code, code);

export function localEndpoint(settings) {
  if (settings.transport !== 'streamable-http' || !URL.canParse(settings.url)) return;
  const url = new URL(settings.url);
  if (url.protocol === 'http:' && ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname) && url.port) {
    return { host: url.hostname.replace(/[\[\]]/g, ''), port: Number(url.port) };
  }
}

function listening(endpoint) {
  return new Promise((resolve, reject) => {
    const socket = createConnection(endpoint);
    const finish = value => { socket.destroy(); resolve(value); };
    socket.once('connect', () => finish(true));
    socket.once('error', error => {
      if (error.code === 'ECONNREFUSED' || error.errors?.every(e => e.code === 'ECONNREFUSED')) finish(false);
      else reject(failure('mcp-offline'));
    });
    socket.setTimeout(1200, () => { socket.destroy(); reject(failure('mcp-timeout')); });
  });
}

async function digest(command) {
  try {
    if (!(await stat(command)).isFile()) throw failure('mcp-launch-failed');
    await access(command, constants.X_OK);
    const hash = createHash('sha256');
    for await (const chunk of createReadStream(command)) hash.update(chunk);
    return hash.digest('hex');
  } catch { throw failure('mcp-launch-failed'); }
}

export async function profile({ command, cwd, args, env }) {
  if (typeof command !== 'string' || !isAbsolute(command) || typeof cwd !== 'string' || !isAbsolute(cwd) ||
      !Array.isArray(args) || !args.every(s => typeof s === 'string' && !s.includes('\0')) ||
      !env || typeof env !== 'object' || Array.isArray(env) ||
      !Object.entries(env).every(([k, v]) => /^[A-Za-z_][A-Za-z_0-9]*$/.test(k) && typeof v === 'string' && !v.includes('\0'))) {
    throw failure('mcp-invalid');
  }
  if (!await stat(cwd).then(s => s.isDirectory(), () => false)) throw failure('mcp-launch-failed');
  return { command, cwd, args, env, digest: await digest(command) };
}

async function suggest(row, endpoint) {
  if (row.name !== 'xiaohongshu-mcp') return { command: '', cwd: '', args: [], env: {} };
  const root = join(homedir(), 'workspace');
  const project = join(root, 'xiaohongshu-mcp');
  const names = ['xiaohongshu-mcp', 'xiaohongshu-mcp-linux-' + (process.arch === 'x64' ? 'amd64' : process.arch)];
  let command = '';
  for (const folder of [project, join(project, 'bin'), root, '/usr/local/bin']) {
    for (const name of names) {
      const path = join(folder, name);
      if (await stat(path).then(s => s.isFile() && (s.mode & 0o111), () => false)) {
        command = path;
        break;
      }
    }
    if (command) break;
  }
  const cwd = command && dirname(command) === root ? root : project;
  const env = process.arch === 'arm64' ? { XHS_BROWSER_BIN: '/opt/chrome-for-testing/chrome-linux-arm64/chrome' } : {};
  // Inspect paths only. Never read or copy browser login data.
  for (const file of [join(cwd, 'cookies.json'), join(project, 'cookies.json'), join(root, 'cookies.json')]) {
    if (await stat(file).then(s => s.isFile(), () => false)) { env.COOKIES_PATH = file; break; }
  }
  return { command, cwd, args: ['-port', '127.0.0.1:' + endpoint.port], env };
}

export class LocalMcpServices {
  #slots = new Map();
  #generation = 0;
  #closed = false;

  async inspect(row) {
    const endpoint = localEndpoint(row.settings);
    const { command, cwd, args, env } = row.service ?? await suggest(row, endpoint);
    return { enabled: !!row.service, online: await listening(endpoint), command, cwd, args, env };
  }

  ensure(row) {
    if (this.#closed) throw failure('mcp-offline');
    let slot = this.#slots.get(row.name);
    if (!slot) {
      slot = { service: row.service, generation: 0, abort: new AbortController() };
      this.#slots.set(row.name, slot);
    }
    if (slot.service !== row.service) throw failure('mcp-conflict');
    // ACP can request tools/list from several sessions at the same time.
    slot.pending ??= this.#start(row, slot).finally(() => { slot.pending = null; });
    return slot.pending;
  }

  async #start(row, slot) {
    const endpoint = localEndpoint(row.settings);
    const signal = slot.abort.signal;
    if (await listening(endpoint)) return slot.generation;
    const { command, args, cwd, env, digest: approved } = row.service;
    if (!slot.child) {
      if (await digest(command) !== approved) throw failure('mcp-binary-changed');
      signal.throwIfAborted();
      if (await listening(endpoint)) return slot.generation;
      signal.throwIfAborted();
      const { HOME, PATH, LANG, TMPDIR } = process.env;
      const child = spawn(command, args, { cwd, env: { HOME, PATH, LANG, TMPDIR, ...env }, stdio: 'ignore' });
      slot.child = child;
      slot.generation = ++this.#generation;
      slot.done = new Promise(resolve => {
        const exited = () => { if (slot.child === child) slot.child = null; resolve(); };
        child.once('error', exited);
        child.once('exit', exited);
      });
    }
    const until = Date.now() + (row.settings.startupTimeoutMs ?? 30000);
    while (slot.child && Date.now() < until) {
      await sleep(100, null, { signal });
      if (await listening(endpoint)) return slot.generation;
    }
    if (!slot.child) throw failure('mcp-launch-failed');
    await this.stop(row.name);
    throw failure('mcp-timeout');
  }

  async stop(name) {
    const slot = this.#slots.get(name);
    if (!slot) return;
    this.#slots.delete(name);
    slot.abort.abort();
    // Never signal a PID found by scanning a port or an external service.
    const child = slot.child;
    if (!child) return;
    child.kill('SIGTERM');
    const timer = setTimeout(() => { if (slot.child === child) child.kill('SIGKILL'); }, 2000);
    try { await slot.done; } finally { clearTimeout(timer); }
  }

  close() {
    this.#closed = true;
    return Promise.all([...this.#slots.keys()].map(name => this.stop(name)));
  }
}
