import { AgentError } from '../agents/errors.js';
import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import { createInterface } from 'node:readline';
import { once } from 'node:events';
import { randomUUID } from 'node:crypto';

async function freePort() {
  const probe = createServer().listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const port = probe.address().port;
  await new Promise(resolve => probe.close(resolve));
  return port;
}

export class DshEngine {
  #child; #start; #args; #pending = new Map();
  endpoint = null;
  onEvents = () => {};
  onChange = () => {};
  constructor(args) { this.#args = args; }

  start() {
    if (this.endpoint) return this.endpoint;
    return this.#start ??= this.#launch().finally(() => { this.#start = undefined; });
  }

  async #launch() {
    const args = [...this.#args];
    const port = await freePort();
    args[args.indexOf('--port') + 1] = String(port);
    const child = this.#child = spawn(process.execPath, args, {
      env: { ...process.env, DSH_GO_MOBILE_CHILD: '1', PUA_DSH_API_KEY: 'session-channel' },
      serialization: 'advanced', stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
    });
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('dsh-timeout')); }, 90000);
      const ended = () => {
        clearTimeout(timer);
        if (this.#child !== child) return;
        this.#child = undefined;
        this.endpoint = null;
        for (const done of this.#pending.values()) done({ error: true });
        this.onChange();
        reject(new Error('dsh-exit'));
      };
      child.once('error', ended);
      child.once('exit', ended);
      child.on('message', msg => {
        if (child !== this.#child) return;
        if (msg?.op === 'response') this.#pending.get(msg.id)?.(msg);
        else if (msg?.op === 'events') this.onEvents(msg.sessionId, msg.events);
      });
      for (const input of [child.stdout, child.stderr]) {
        createInterface({ input }).on('line', line => {
          const token = line.match(/https?:\/\/(?:127\.0\.0\.1|localhost):([0-9]+)[^\s'"]*?[?&#]token=([\w.~%-]+)/);
          if (token) {
            if (Number(token[1]) !== port || this.#child !== child || this.endpoint) return;
            clearTimeout(timer);
            this.endpoint = { baseUrl: 'http://127.0.0.1:' + port, token: token[2] };
            this.onChange();
            resolve(this.endpoint);
          } else if (!line.includes('token=')) console.error(line);
        });
      }
    });
  }

  catalog() { return this.endpoint ? this.request({ op: 'catalog' }) : null; }

  request(message) {
    if (!this.#child?.connected) return Promise.reject(new Error('dsh-disconnected'));
    return new Promise((resolve, reject) => {
      const id = randomUUID();
      const done = ({ result, error }) => {
        clearTimeout(timer);
        this.#pending.delete(id);
        if (error?.code) reject(new AgentError(error.code, error.message));
        else if (error) reject(new Error(typeof error === 'string' ? error : 'dsh-' + message.op));
        else resolve(result);
      };
      const timeout = { open: 120000, prompt: 65000, close: 30000 }[message.op] ?? 15000;
      const timer = setTimeout(() => done({ error: true }), timeout);
      this.#pending.set(id, done);
      this.#child.send({ ...message, id }, error => { if (error) done({ error }); });
    });
  }

  async stop() {
    if (this.#start && !this.#child) await this.#start.catch(() => {});
    const child = this.#child;
    if (!child) return;
    const exited = once(child, 'exit');
    child.kill();
    const force = setTimeout(() => child.kill('SIGKILL'), 5000);
    try { await exited; } finally { clearTimeout(force); }
  }
}
