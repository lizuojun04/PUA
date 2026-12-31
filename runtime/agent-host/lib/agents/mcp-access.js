import { MCP_MANAGER } from './mcp-names.js';
import { proxyEnvironment } from './network.js';
import { createHash, randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { setTimeout as sleep } from 'node:timers/promises';
import { join } from 'node:path';
import { AgentError } from './errors.js';

const fail = (code, text) => new AgentError('mcp-' + code, text);
export const fingerprint = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');
export function mcpFailure(error) {
  if (error instanceof AgentError && error.code.startsWith('mcp-')) return error.code;
  const code = error?.cause?.code ?? error?.code;
  if (['ECONNREFUSED', 'ECONNRESET', 'EPIPE', 'ENOTFOUND', 'UND_ERR_SOCKET', -32000].includes(code)) return 'mcp-offline';
  if (['ETIMEDOUT', 'UND_ERR_CONNECT_TIMEOUT', -32001].includes(code) || error?.name === 'TimeoutError') return 'mcp-timeout';
  return 'mcp-operation-failed';
}

const strings = map => Object.values(map ?? {}).every(value => typeof value === 'string' && !value.includes('${'));

export function supported(config) {
  if (config.oauth || config.credential || !strings(config.env) || !strings(config.headers)) return false;
  if (config.transport === 'stdio') {
    return !!config.command && strings([config.command, config.cwd ?? '', ...(config.args ?? [])]);
  }
  return config.transport === 'streamable-http' && strings([config.url]) && /^https?:\/\//.test(config.url);
}

export async function connectMcp(anchor, settings) {
  const require = createRequire(anchor);
  const { Client, StreamableHTTPClientTransport } = require('@modelcontextprotocol/client');
  const { StdioClientTransport } = require('@modelcontextprotocol/client/stdio');
  const client = new Client({ name: 'pua', version: '1.0' });
  const transport = settings.transport === 'stdio'
    ? new StdioClientTransport({ command: settings.command, args: settings.args ?? [], cwd: settings.cwd || undefined,
        env: { ...proxyEnvironment(), ...settings.env }, stderr: 'ignore' })
    : new StreamableHTTPClientTransport(new URL(settings.url), { requestInit: { headers: settings.headers } });
  try {
    await client.connect(transport, { timeout: settings.startupTimeoutMs ?? 30000 });
    return client;
  } catch (error) {
    await client.close().catch(() => {});
    throw error;
  }
}

export class McpAccess {
  #dir; #file; #read; #connect; #tail = Promise.resolve();
  #clients = new Map();
  #schemas = new Map();
  #grants;
  constructor(dir, read, connect) {
    this.#dir = dir;
    this.#file = join(dir, 'mcp-access.json');
    this.#read = read;
    this.#connect = connect;
  }

  async #load() {
    if (this.#grants) return;
    let grants;
    try { grants = JSON.parse(await readFile(this.#file, 'utf8')); }
    catch (error) {
      if (error.code !== 'ENOENT') throw fail('read', 'Cannot read MCP access settings');
      grants = [];
    }
    this.#grants ??= new Map(grants);
  }

  #policy(row) {
    const grant = this.#grants.get(row.name);
    if (!row.available) return { agents: [], shared: false };
    const active = grant?.revision === row.revision ? grant : undefined;
    const agents = active?.agents ?? (row.initialAgent ? [row.initialAgent] : []);
    return { agents: agents.filter(id => !row.excludedAgents?.includes(id)), shared: !!active?.shared && row.shareable !== false };
  }

  async list() {
    await this.#load();
    return { servers: [...(await this.#read()).values()].map(row => {
      const { name, source, nativeAccess, revision, available, excludedAgents = [], shareable = true } = row;
      const { agents, shared } = this.#policy(row);
      return { name, source, nativeAccess, revision, available, agents, shared, ...row.info, excludedAgents, shareable, version: fingerprint([revision, agents, shared, excludedAgents, shareable]) };
    }) };
  }

  mutate(fn) {
    const task = this.#tail.then(async () => {
      await this.#load();
      return fn(row => this.#policy(row));
    });
    this.#tail = task.catch(() => {});
    return task;
  }

  async #store(grants) {
    await mkdir(this.#dir, { recursive: true, mode: 0o700 });
    const tmp = this.#file + '.' + randomUUID();
    await writeFile(tmp, JSON.stringify([...grants]), { mode: 0o600, flag: 'wx' });
    await rename(tmp, this.#file);
  }

  save({ name, version, agents, shared }, removeOriginal, authorize) {
    const save = this.mutate(async () => {
      const row = (await this.list()).servers.find(item => item.name === name);
      if (!row?.available || row.version !== version) throw fail('conflict', 'Reload the MCP server before saving');
      if (!Array.isArray(agents) || !agents.every(id => typeof id === 'string' && id && !row.excludedAgents.includes(id)) ||
          typeof shared !== 'boolean') throw fail('invalid', 'Invalid MCP access settings');
      if (!row.shareable && shared) throw fail('invalid', 'This connector owns its connection');
      authorize?.();
      const next = new Map(this.#grants);
      if (agents.length || row.origin) next.set(name, { revision: row.revision, agents: [...new Set(agents)], shared });
      else next.delete(name);
      await this.#store(next);
      if (removeOriginal) {
        try { await removeOriginal(); }
        catch (error) { await this.#store(this.#grants); throw error; }
      }
      this.#grants = next;
      await this.release(name);
      return this.list();
    });
    return this.onChange ? save.then(async result => {
      await this.onChange();
      return result;
    }) : save;
  }

  async #open(row, slot) {
    const retries = row.settings.reconnect;
    const signal = slot.abort.signal;
    for (let attempt = 0; ; attempt++) {
      signal.throwIfAborted();
      try {
        const client = await this.#connect(row.settings, row.source);
        if (row.source === 'mobile') {
          client.onclose = () => { slot.disconnected = true; };
        }
        return client;
      } catch (error) {
        if (row.info?.localHttp || row.source !== 'mobile' || !retries?.enabled || attempt >= (retries.maxAttempts ?? 10)) {
          if (row.info?.localHttp && mcpFailure(error) === 'mcp-operation-failed') {
            throw fail('initialize', 'Local MCP initialization failed');
          }
          throw error;
        }
        await sleep(Math.min((retries.initialDelayMs ?? 500) * 2 ** attempt, retries.maxDelayMs ?? 30000), undefined, { signal });
      }
    }
  }

  rememberTools(row, result) {
    if (!result.nextCursor && result.tools?.length) {
      this.#schemas.set(row.name, { revision: row.revision, tools: result.tools });
    }
  }

  agentIds = () => [];

  async lend(backend, lifetime, approve) {
    await this.#load();
    const id = randomUUID();
    const allowed = new Map();
    const deferred = new Set();
    const servers = [];
    const attached = row => allowed.get(row.name) === row.revision;
    const manager = this.manager?.(backend, approve, attached);
    const permitted = row => !lifetime.aborted && !!row && (manager || attached(row)) && this.#policy(row).agents.includes(backend);
    const granted = async () => (await this.list()).servers.filter(row => row.agents.includes(backend));
    const update = rows => {
      allowed.clear();
      deferred.clear();
      for (const row of rows) {
        allowed.set(row.name, row.revision);
        if (manager && row.source !== 'builtin') deferred.add(row.name);
      }
      servers.splice(0, servers.length, ...allowed.keys());
      if (manager) servers.push(MCP_MANAGER);
    };
    if (this.#grants.size || this.managed) update(await granted());
    if (servers.length) lifetime.addEventListener('abort', () => {
      void this.#release(slot => slot.owner === id);
    }, { once: true });
    const permits = async name => permitted((await this.#read()).get(name));
    const request = async (name, method, params, signal) => {
      if (manager && name === MCP_MANAGER) {
        lifetime.throwIfAborted();
        return manager(method, params, AbortSignal.any([signal, lifetime]), async (server, op, input) => {
          if (server === MCP_MANAGER || server === 'peers' || server === 'phone') throw fail('denied', 'Invalid server');
          return request(server, op, input, signal);
        });
      }
      const row = (await this.#read()).get(name);
      if (!permitted(row)) throw fail('denied', 'MCP access revoked');
      if (method === 'tools/catalog') {
        const known = this.#schemas.get(name);
        return { tools: known?.revision === row.revision ? known.tools : [] };
      }
      let generation;
      if (row.service) {
        generation = await this.prepare(row);
        signal.throwIfAborted();
        const current = (await this.#read()).get(name);
        if (lifetime.aborted || current?.revision !== row.revision || !this.#policy(current).agents.includes(backend))
          throw fail('denied', 'MCP access changed');
      }
      const owner = this.#policy(row).shared ? 'shared' : id;
      const key = owner + '/' + name;
      let slot = this.#clients.get(key);
      if (slot && (slot.generation !== generation || slot.disconnected && row.settings.reconnect?.enabled !== false)) {
        void this.#release(item => item === slot);
        slot = null;
      }
      if (!slot) {
        slot = { name, owner, generation, busy: 0, abort: new AbortController(), closeMs: row.settings.closeTimeoutMs ?? 5000 };
        slot.client = this.#open(row, slot);
        this.#clients.set(key, slot);
      }
      clearTimeout(slot.timer);
      slot.busy++;
      try {
        const client = await slot.client;
        slot.ready = true;
        signal.throwIfAborted();
        if (this.#clients.get(key) !== slot) throw fail('denied', 'MCP access changed');
        if (method.startsWith('resources/')) {
          const supported = client.getServerCapabilities ? client.getServerCapabilities()?.resources : client.listResources;
          if (method === 'resources/list') return supported
            ? await client.listResources({ cursor: params?.cursor }, { signal }) : { resources: [] };
          if (method === 'resources/templates/list') return supported
            ? await client.listResourceTemplates({ cursor: params?.cursor }, { signal }) : { resourceTemplates: [] };
          if (method === 'resources/read' && supported && typeof params?.uri === 'string')
            return await client.readResource({ uri: params.uri }, { signal });
          throw fail('unsupported', 'Unsupported MCP resource request');
        }
        if (method === 'tools/list') {
          const result = await client.listTools({ cursor: params?.cursor }, { signal });
          if (!params?.cursor && deferred.has(name)) this.rememberTools(row, result);
          return result;
        }
        if (method === 'tools/call') return await client.callTool({ name: params.name, arguments: params.arguments ?? {} },
          { signal, timeout: row.settings.toolCallTimeoutMs ?? 60000 });
        throw fail('unsupported', 'Unknown MCP operation');
      } catch (error) {
        if (!signal.aborted && this.#clients.get(key) === slot && !slot.ready) {
          this.#clients.delete(key);
          await slot.client.then(c => c.close()).catch(() => {});
        }
        if (slot.ready && row.settings.transport === 'streamable-http' && !signal.aborted) slot.disconnected = true;
        throw error;
      } finally {
        if (!--slot.busy && this.#clients.get(key) === slot) {
          slot.timer = setTimeout(() => void this.#release(s => s === slot), 5 * 60000);
          slot.timer.unref();
        }
      }
    };
    return { servers, deferred, allowed, update, granted: manager && granted, permits, request };
  }

  async #release(match) {
    const closing = [];
    for (const [key, slot] of this.#clients) {
      if (!match(slot)) continue;
      this.#clients.delete(key);
      clearTimeout(slot.timer);
      slot.abort.abort();
      const timeout = new AbortController();
      const closed = slot.client.then(c => c.close()).finally(() => timeout.abort());
      closing.push(Promise.race([closed, sleep(slot.closeMs, null, { signal: timeout.signal })]).catch(() => {}));
    }
    await Promise.all(closing);
  }

  release(name) {
    this.#schemas.delete(name);
    return this.#release(slot => slot.name === name);
  }
  async refreshNetwork() {
    await this.#release(slot => !slot.busy);
    await this.restartServices?.();
  }

  close() { return this.#release(() => true); }
}
