// Native DSH has a separate lifetime and its own owner credential.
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
  generation = 0;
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
      env: { ...process.env, DSH_GO_MOBILE_CHILD: '1' },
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
        this.#detach();
        this.onChange(++this.generation);
        reject(new Error('dsh-exit'));
      };
      child.once('error', ended);
      child.once('exit', ended);
      child.on('message', msg => {
        if (child !== this.#child) return;
        if (msg?.op === 'response') this.#pending.get(msg.id)?.(msg);
        else this.#event(msg);
      });
      for (const input of [child.stdout, child.stderr]) {
        createInterface({ input }).on('line', line => {
          const token = line.match(/https?:\/\/(?:127\.0\.0\.1|localhost):([0-9]+)[^\s'"]*?[?&#]token=([\w.~%-]+)/);
          if (token) {
            if (Number(token[1]) !== port || this.#child !== child || this.endpoint) return;
            clearTimeout(timer);
            this.endpoint = { baseUrl: 'http://127.0.0.1:' + port, token: token[2] };
            this.onChange(++this.generation);
            resolve(this.endpoint);
          } else if (!line.includes('token=')) console.error(line);
        });
      }
    });
  }

  #sessions = [];
  #calls = new Map();
  #delegation = false;
  getPeers;
  #detach() {
    for (const abort of this.#calls.values()) abort.abort();
    this.#calls.clear();
    for (const row of this.#sessions) this.getPeers().gone(row.key);
    this.#sessions = [];
    this.#delegation = false;
  }

  #event(msg) {
    if (!this.#delegation) return;
    if (msg.op === 'cancel') return this.#calls.get(msg.id)?.abort();
    if (msg.op !== 'event' && msg.op !== 'call') return;
    this.#sessions = msg.sessions;
    const peers = this.getPeers();
    if (msg.op === 'event') {
      if (['alive','started','took','said','doing','planned','ended','rested','gone','asking'].includes(msg.name)) {
        peers[msg.name](...msg.args);
      }
      return;
    }
    if (!msg.key?.startsWith('dsh/')) return;
    const abort = new AbortController(), child = this.#child;
    this.#calls.set(msg.id, abort);
    const reply = payload => {
      this.#calls.delete(msg.id);
      if (child.connected) child.send({ op: 'reply', id: msg.id, ...payload });
    };
    peers.call(msg.key, msg.tool, msg.args, abort.signal).then(result => reply({ result }),
      () => reply({ error: 'peer-call-failed' }));
  }

  driver = {
    owns: key => key.startsWith('dsh/'),
    agents: async () => this.#delegation ? [{ id: 'dsh', label: 'DSH' }] : [],
    sessions: () => this.#sessions,
    describe: key => this.#sessions.find(row => row.key === key),
    idle: key => !this.driver.describe(key)?.busy,
    ...Object.fromEntries(['open','deliver','stop','answer','read','setMode'].map(name =>
      [name, (...args) => this.#request({ op: 'driver', name, args })])),
  };

  async register(servers, peers) {
    if (!this.endpoint) return;
    if (!peers && this.#delegation) this.#detach();
    this.#sessions = await this.#request({ op: 'register', servers, peers });
    this.#delegation = peers;
  }

  activity() { return this.#request({ op: 'activity' }); }

  catalog() { return this.endpoint ? this.#request({ op: 'catalog' }) : null; }

  activeConnectors = 0;
  async official(request, signal) {
    this.activeConnectors++;
    try {
      signal.throwIfAborted();
      const cold = !this.endpoint;
      await this.start();
      if (cold) this.onDemand?.();
      signal.throwIfAborted();
      return await this.#request({ op: 'official', request }, signal);
    } finally { this.activeConnectors--; }
  }

  #request(message, signal) {
    if (!this.#child?.connected) return Promise.reject(new Error('dsh-disconnected'));
    return new Promise((resolve, reject) => {
      const id = randomUUID();
      const child = this.#child;
      const cancel = () => {
        if (child.connected) child.send({ op: 'cancel-official', id }, () => {});
        done({ error: true });
      };
      const done = ({ result, error }) => {
        signal?.removeEventListener('abort', cancel);
        clearTimeout(timer);
        this.#pending.delete(id);
        if (error) reject(new Error('dsh-' + message.op));
        else resolve(result);
      };
      const timeout = { driver: 65000, official: 65000, catalog: 15000 }[message.op] ?? 5000;
      const timer = setTimeout(signal ? cancel : () => done({ error: true }), timeout);
      signal?.addEventListener('abort', cancel, { once: true });
      this.#pending.set(id, done);
      this.#child.send({ ...message, id }, error => { if (error) done({ error }); });
    });
  }

  async stop() {
    const child = this.#child;
    if (!child) return;
    const exited = once(child, 'exit');
    child.kill();
    const force = setTimeout(() => child.kill('SIGKILL'), 5000);
    try { await exited; } finally { clearTimeout(force); }
  }
}
