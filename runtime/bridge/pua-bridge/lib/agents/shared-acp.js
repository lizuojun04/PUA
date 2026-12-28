import { resolve } from 'node:path';
import { routeKey } from './network.js';
import { AgentError } from './errors.js';
import { openCodeListener } from './native-agent.js';

export function multiplex(launch, Connection, onExit, onIdle) {
  const clients = new Set();
  const owners = new Map();
  const closing = new Map();
  let init, canClose;
  const connection = new Connection(launch, {
    notification(method, params) {
      owners.get(params?.sessionId)?.notification(method, params);
    },
    request(method, params) {
      const owner = owners.get(params?.sessionId);
      if (owner) return owner.request(method, params);
      if (method === 'session/request_permission') return Promise.resolve({ outcome: { outcome: 'cancelled' } });
      return Promise.reject(new Error('Unknown ACP session'));
    },
    stderr(line) { clients.values().next().value?.stderr(line); },
    exit(info) {
      onExit?.();
      for (const client of clients) client.exit(info);
      clients.clear();
      owners.clear();
    },
  });
  function attach(handlers) {
    clients.add(handlers);
    let id;
    let attached = false;
    function claim(sessionId) {
      if (!sessionId) return;
      if (owners.has(sessionId) && owners.get(sessionId) !== handlers)
        throw new Error('ACP session already in use');
      owners.set(sessionId, handlers);
      id = sessionId;
    }
    async function close() {
      if (!clients.delete(handlers)) return;
      if (id) owners.delete(id);
      handlers.exit({ code: 0, signal: null });
      if (attached && id && canClose && connection.alive) {
        const pending = connection.request('session/close', { sessionId: id }, undefined, undefined,
          AbortSignal.timeout(3000)).catch(() => {});
        closing.set(id, pending);
        await pending;
        closing.delete(id);
      }
      if (!clients.size) await onIdle?.();
    }
    return {
      get alive() { return clients.has(handlers) && connection.alive; },
      async request(method, params, receive, error, signal) {
        if (!this.alive) throw new Error('ACP session is closed');
        if (method === 'initialize') {
          init ??= connection.request(method, params, undefined, undefined, AbortSignal.timeout(15000)).then(value => {
            canClose = !!value.agentCapabilities?.sessionCapabilities?.close;
            return value;
          }).catch(error => {
            init = undefined;
            throw error;
          });
          const response = await init;
          receive?.(response);
          return response;
        }
        const restoring = method === 'session/load' || method === 'session/resume';
        if (restoring) {
          const pending = closing.get(params.sessionId);
          if (pending) await pending;
          if (!this.alive) throw new Error('ACP session is closed');
          // Route history during load, but never close a session whose owner
          // rejected our request. Ownership is confirmed by the reply.
          claim(params.sessionId);
        }
        if (params?.sessionId && id !== params.sessionId) throw new Error('Wrong ACP session');
        return connection.request(method, params, value => {
          if (!this.alive) return;
          if (method === 'session/new') claim(value.sessionId);
          if (restoring || method === 'session/new') attached = true;
          receive?.(value);
        }, error, signal);
      },
      notify(method, params) {
        if (this.alive && id && id === params?.sessionId) connection.notify(method, params);
      },
      close,
    };
  }
  return { attach, connection, clients, owners };
}

export class SharedAcp {
  #servers = new Map();

  #pending = new Map();

  async prepare(id, launch, Connection, root) {
    const workspace = resolve(launch.cwd ?? process.cwd());
    const key = JSON.stringify([id, workspace]);
    while (this.#pending.has(key)) await this.#pending.get(key);
    const task = this.#open(id, workspace, key, launch, Connection, root);
    this.#pending.set(key, task);
    try { return await task; }
    finally { if (this.#pending.get(key) === task) this.#pending.delete(key); }
  }

  async #open(id, workspace, key, launch, Connection, root) {
    const env = { ...process.env, ...launch.env };
    const openCode = id === 'acp:opencode';
    if (launch.args.length !== 1 || launch.args[0] !== 'acp') return;
    if (openCode ? env.PUA_OPENCODE_API_KEY || env.OPENCODE_CONFIG || env.OPENCODE_CONFIG_CONTENT || env.OPENCODE_AUTH_CONTENT
      : id !== 'acp:agy' || env.GEMINI_API_KEY || env.GOOGLE_GEMINI_BASE_URL) return;
    // ACP updates are session-scoped, but some servers accumulate workspace
    // roots for the lifetime of the process, including across session/load.
    const current = this.#servers.get(key);
    if (current?.connection.alive) {
      if (current.command === launch.command && current.route === routeKey(env)) return current.attach;
      if (current.clients.size) return;
    }
    if (current) await this.#close(key, current);
    let shared;
    const listener = openCode ? await openCodeListener(root, workspace, () => [...shared.owners.keys()]) : undefined;
    const release = () => {
      if (this.#servers.get(key)?.connection !== shared.connection) return;
      listener?.close();
      this.#servers.delete(key);
    };
    const idle = async () => {
      if (listener && !await listener.idle()) return;
      if (shared.clients.size || this.#servers.get(key)?.connection !== shared.connection) return;
      await this.#close(key, { ...shared, listener });
    };
    try {
      shared = multiplex(listener ? listener.launch(launch) : launch, Connection, release, idle);
    } catch (error) {
      listener?.close();
      throw error;
    }
    this.#servers.set(key, { ...shared, id, listener, route: routeKey(env), command: launch.command });
    return shared.attach;
  }

  async #close(key, server) {
    this.#servers.delete(key);
    server.listener?.close();
    await server.connection.close();
  }

  async resting(id) {
    for (const server of this.#servers.values()) {
      if (server.id === id && server.listener && !await server.listener.idle())
        throw new AgentError('agent-busy', 'Check for active native OpenCode sessions before maintenance.');
    }
  }

  async stop(id) {
    await Promise.all([...this.#servers].filter(([, server]) => server.id === id)
      .map(([key, server]) => this.#close(key, server)));
  }

  async dispose() {
    await Promise.allSettled(this.#pending.values());
    await Promise.all([...this.#servers].map(([key, server]) => this.#close(key, server)));
  }
}
