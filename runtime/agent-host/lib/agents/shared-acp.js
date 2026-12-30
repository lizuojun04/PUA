import { resolve } from 'node:path';
import { routeKey } from './network.js';
import { AgentError } from './errors.js';
import { adapterPolicy } from './harness-policy.js';

export function multiplex(launch, Connection, onExit, onIdle, service) {
  const clients = new Set();
  const owners = new Map();
  const closing = new Map();
  const creating = new Set();
  const early = new Map();
  function ownerFor(id) {
    return owners.get(id) ?? [...clients].find(client => client.owns?.(id));
  }
  function finishCreation(client) {
    if (!creating.delete(client)) return;
    for (const [id, pending] of early) {
      pending.candidates.delete(client);
      if (!pending.candidates.size) early.delete(id);
    }
  }
  let init, canClose, canRename;
  const connection = new Connection(launch, {
    notification(method, params) {
      if (method === 'auth/status_update') {
        for (const client of clients) client.notification(method, params);
        return;
      }
      if (method === 'elicitation/complete')
        return [...clients].find(c => c.elicitation?.(params?.elicitationId))?.notification(method, params);
      const id = params?.sessionId;
      const owner = ownerFor(id);
      if (owner) return owner.notification(method, params);
      if (method !== 'session/update' || !id || !creating.size || closing.has(id)) return;
      if (!early.has(id)) early.set(id, { candidates: new Set(creating), updates: [] });
      early.get(id).updates.push(params);
    },
    request(method, params, signal) {
      const owner = ownerFor(params?.sessionId);
      if (owner) return owner.request(method, params, signal);
      if (method === 'session/request_permission') return Promise.resolve({ outcome: { outcome: 'cancelled' } });
      return Promise.reject(new Error('Unknown ACP session'));
    },
    stderr(line) { clients.values().next().value?.stderr(line); },
    exit(info) {
      onExit?.();
      for (const client of clients) client.exit(info);
      clients.clear();
      owners.clear();
      early.clear();
      creating.clear();
    },
  });
  function attach(handlers) {
    clients.add(handlers);
    let id;
    let attached = false;
    const forks = new Set();
    function claim(sessionId) {
      if (!sessionId) return;
      const owner = ownerFor(sessionId);
      if (owner && owner !== handlers)
        throw new Error('ACP session already in use');
      owners.set(sessionId, handlers);
      id = sessionId;
    }
    async function close() {
      if (!clients.delete(handlers)) return;
      finishCreation(handlers);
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
      service,
      get alive() { return clients.has(handlers) && connection.alive; },
      async request(method, params, receive, error, signal) {
        if (!this.alive) throw new Error('ACP session is closed');
        if (method === 'initialize') {
          init ??= connection.request(method, params, undefined, undefined, AbortSignal.timeout(15000)).then(value => {
            canRename = !!value.agentCapabilities?.sessionCapabilities?.title;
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
          claim(params.sessionId);
        }
        if (forks.has(params?.sessionId) && (method === 'session/set_title' || method === 'session/close')) {
          if (method === 'session/close' || !canClose) forks.delete(params.sessionId);
          if (!owners.has(params.sessionId)) return connection.request(method, params, receive, error, signal);
        }
        if (params?.sessionId && id !== params.sessionId) throw new Error('Wrong ACP session');
        if (method === 'session/new') {
          creating.add(handlers);
          try {
            return await connection.request(method, params, value => {
              if (!this.alive) return;
              claim(value.sessionId);
              attached = true;
              receive?.(value);
              for (const [target, pending] of early) {
                if (!pending.candidates.has(handlers) || ownerFor(target) !== handlers) continue;
                early.delete(target);
                for (const update of pending.updates) handlers.notification('session/update', update);
              }
            }, error, signal);
          } finally {
            finishCreation(handlers);
          }
        }
        return connection.request(method, params, value => {
          if (!this.alive) return;
          if (method === 'session/fork' && (canClose || canRename) && value.sessionId && !owners.has(value.sessionId)) forks.add(value.sessionId);
          if (method === 'session/delete') attached = false;
          if (restoring) attached = true;
          receive?.(value);
        }, error, signal);
      },
      notify(method, params) {
        if (this.alive && id && ownerFor(params?.sessionId) === handlers) connection.notify(method, params);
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
    const { pool } = adapterPolicy(id);
    if (!pool || launch.args.length !== 1 || launch.args[0] !== 'acp' || pool.excludes.some(name => env[name])) return;
    const current = this.#servers.get(key);
    if (current?.connection.alive) {
      if (current.command === launch.command && current.route === routeKey(env)) return current.attach;
      if (current.clients.size) return;
    }
    if (current) await this.#close(key, current);
    let shared;
    const listener = await pool.listener?.(root, workspace, () => [...shared.owners.keys()]);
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
      shared = multiplex(listener ? listener.launch(launch) : launch, Connection, release, idle, listener?.service);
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
        throw new AgentError('agent-busy', 'Finish active native sessions before maintenance.');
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
