import { AgentError } from './errors.js';
import { openCodeListener } from './native-agent.js';

// ACP initialization is per transport. Permissions, events, cancellation and
// replay belong exclusively to the session using the corresponding id.
export function multiplex(launch, Connection, onExit) {
  const clients = new Set();
  const owners = new Map();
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
      if (id && canClose && connection.alive) {
        await connection.request('session/close', { sessionId: id }, undefined, undefined,
          AbortSignal.timeout(3000)).catch(() => {});
      }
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
        if (method === 'session/load' || method === 'session/resume') claim(params.sessionId);
        if (params?.sessionId && id !== params.sessionId) throw new Error('Wrong ACP session');
        return connection.request(method, params, value => {
          if (!this.alive) return;
          if (method === 'session/new') claim(value.sessionId);
          receive?.(value);
        }, error, signal);
      },
      notify(method, params) {
        if (this.alive && id && id === params?.sessionId) connection.notify(method, params);
      },
      close,
    };
  }
  return { attach, connection, clients };
}

export class SharedAcp {
  #servers = new Map();

  async prepare(id, launch, Connection, root) {
    const env = { ...process.env, ...launch.env };
    const openCode = id === 'acp:opencode';
    if (launch.args.length !== 1 || launch.args[0] !== 'acp') return;
    if (openCode ? env.PUA_OPENCODE_API_KEY || env.OPENCODE_CONFIG || env.OPENCODE_CONFIG_CONTENT || env.OPENCODE_AUTH_CONTENT
      : id !== 'acp:agy' || env.GEMINI_API_KEY || env.GOOGLE_GEMINI_BASE_URL) return;
    const current = this.#servers.get(id);
    if (current?.connection.alive) {
      if (current.command === launch.command) return current.attach;
      if (current.clients.size) return;
    }
    if (current) await this.stop(id);
    const listener = openCode ? await openCodeListener(root) : undefined;
    const shared = multiplex(listener ? listener.launch(launch) : launch, Connection, () => {
      if (this.#servers.get(id)?.connection !== shared.connection) return;
      listener?.close();
      this.#servers.delete(id);
    });
    this.#servers.set(id, { ...shared, listener, command: launch.command });
    return shared.attach;
  }

  async resting(id) {
    const listener = this.#servers.get(id)?.listener;
    if (listener && !await listener.idle())
      throw new AgentError('agent-busy', 'Check for active native OpenCode sessions before maintenance.');
  }

  async stop(id) {
    const server = this.#servers.get(id);
    if (!server) return;
    this.#servers.delete(id);
    server.listener?.close();
    await server.connection.close();
  }

  async dispose() {
    await Promise.all([...this.#servers.keys()].map(id => this.stop(id)));
  }
}
