import { createHash, randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { packageOf, preparePackage, launchSettings, removePackage } from './mcp-packages.js';
import { PeerServer } from '../agents/peer-server.js';
import { LocalMcpServices, localEndpoint, profile } from './local-mcp.js';
import { McpAccess, connectMcp, supported, mcpFailure } from '../agents/mcp-access.js';

async function load(file) {
  try { return JSON.parse(await readFile(file, 'utf8')); }
  catch (error) { if (error.code !== 'ENOENT') throw error; return []; }
}

async function store(file, rows) {
  const tmp = file + '.' + randomUUID();
  await writeFile(tmp, JSON.stringify(rows), { mode: 0o600, flag: 'wx' });
  await rename(tmp, file);
}

function entry(name, settings, source = 'mobile') {
  return { name, source, settings, available: true, dsh: false,
    revision: createHash('sha256').update(JSON.stringify([source, settings])).digest('hex') };
}

export async function mobileCatalog({ dir, engine, phone, anchor, web, connectors }) {
  await mkdir(dir, { recursive: true, mode: 0o700 });
  const services = new LocalMcpServices();
  const cache = join(dir, 'dsh-mcp.json'), file = join(dir, 'mobile-mcp.json');
  let mirror = (await load(cache)).filter(row => row.source !== 'official'), own = await load(file);
  let tail = Promise.resolve();
  const serialize = fn => {
    const result = tail.then(fn);
    tail = result.catch(() => {});
    return result;
  };
  async function entries() {
    const rows = await engine.catalog();
    if (rows && JSON.stringify(rows) !== JSON.stringify(mirror)) {
      await store(cache, rows);
      mirror = rows;
    }
    const all = new Map(mirror.map(row => [row.name, row]));
    for (const row of own) {
      const pkg = packageOf(row.settings);
      const info = {
        ...(localEndpoint(row.settings) && { localHttp: true, supervised: !!row.service }),
        ...(row.initialAgent && { origin: row.initialAgent, manageable: row.managedByAgent }),
        ...(pkg && { packageName: pkg.name, packageVersion: pkg.version, packageKind: pkg.kind }),
      };
      all.set(row.name, { ...row, info, available: !all.has(row.name) });
    }
    for (const row of connectors?.rows() ?? []) all.set(row.name, row);
    all.delete('dsh_go_mcp');
    all.set('peers', entry('peers', {}, 'builtin'));
    if (phone) all.set('phone', entry('phone', phone, 'builtin'));
    if (web.key) all.set('web_search', entry('web_search', { web: true }, 'builtin'));
    return all;
  }
  const access = new McpAccess(dir, () => serialize(entries), async (settings, source) => {
    if (source !== 'official') return settings.web ? web.connect() : connectMcp(anchor, source === 'mobile' ? await launchSettings(dir, settings) : settings);
    const lifetime = new AbortController();
    const request = (method, params, signal) => connectors.request({ ...settings, method, params },
      AbortSignal.any([signal, lifetime.signal]));
    return {
      listTools: (params, { signal }) => request('tools/list', params, signal),
      callTool: (params, { signal }) => request('tools/call', params, signal),
      close: () => lifetime.abort(),
    };
  });
  access.restrictPeers = true;
  access.prepare = row => {
    if (!own.some(item => item.service === row.service)) throw new Error('mcp-conflict');
    return services.ensure(row);
  };
  async function restore() {
    if (!own.some(row => row.service)) return;
    const granted = (await access.list()).servers;
    for (const row of own) {
      if (!row.service) continue;
      if (granted.some(r => r.name === row.name && r.revision === row.revision && r.agents.length)) {
        // Startup must not block unrelated sessions or the Host's ready signal.
        void services.ensure(row).catch(error => {
          if (error.name !== 'AbortError') console.error('[agents] local MCP startup:', mcpFailure(error));
        });
      } else await services.stop(row.name);
    }
  }
  access.restore = restore;
  const relay = new PeerServer(null, dir, 'dsh-relay');
  let loan, managerLoan, sync = Promise.resolve();
  access.detach = () => { loan?.end(); managerLoan?.end(); loan = managerLoan = null; };
  access.shutdown = () => { access.detach(); return Promise.all([relay.close(), services.close()]); };
  access.onChange = (restoreServices = true) => {
    const changed = sync.then(async () => {
      if (restoreServices) await restore();
      loan?.end();
      if (!engine.endpoint) return;
      // Refreshing DSH tool registrations must not kill the management call
      // that initiated the change. Its relay lives as long as the engine.
      if (access.manager && !managerLoan) {
        managerLoan = await relay.lend({
          restrictPeers: true,
          lend: async (id, signal) => {
            const mcp = await access.lend(id, signal);
            return { servers: ['dsh_go_mcp'], permits: () => false, request: (name, ...args) => {
              if (name !== 'dsh_go_mcp') throw new Error('mcp-denied');
              return mcp.request(name, ...args);
            } };
          },
        }, 'dsh');
      }
      loan = await relay.lend(access, 'dsh');
      const servers = loan.servers.map(server => {
        if (server.name === 'dsh_go_mcp') return managerLoan.servers[0];
        if (server.name === 'phone') return { name: 'phone', ...phone };
        const settings = own.find(row => row.name === server.name)?.settings;
        if (!settings) return server;
        const { toolLoading, toolCallTimeoutMs, startupTimeoutMs, closeTimeoutMs, reconnect } = settings;
        return { ...server, toolLoading, toolCallTimeoutMs, startupTimeoutMs, closeTimeoutMs, reconnect };
      });
      await engine.register(servers, Boolean(loan.server));
    });
    sync = changed.catch(() => {});
    return changed;
  };
  if (connectors) connectors.changed = name => {
    void access.release(name).then(access.onChange).catch(() => console.error('[agents] connector refresh failed'));
  };
  access.managed = () => serialize(() => own);
  access.settings = ({ name, revision }) => serialize(async () => {
    const row = own.find(r => r.name === name && r.revision === revision);
    if (!row) throw new Error('mcp-conflict');
    return { settings: row.settings };
  });
  // Only the owner endpoint may bind a command. Keep this outside settings:
  // mcp_install, CLI imports and network MCP metadata cannot supply it.
  access.service = async ({ name, revision, launch }) => {
    const current = () => {
      const row = own.find(r => r.name === name && r.revision === revision);
      if (!row || !localEndpoint(row.settings)) throw new Error('mcp-conflict');
      return row;
    };
    const before = current();
    if (launch === undefined) return services.inspect(before);
    const service = launch == null ? undefined : await profile(launch);
    const updated = await access.mutate(policy => serialize(async () => {
      if (current() !== before) throw new Error('mcp-conflict');
      const row = { ...before, service };
      const next = own.map(r => r === before ? row : r);
      await store(file, next);
      own = next;
      await access.release(name);
      await services.stop(name);
      return { row, assigned: policy(row).agents.length > 0 };
    }));
    if (!service) return { enabled: false };
    if (!updated.assigned) return { enabled: true, status: 'unassigned' };
    let client;
    try {
      await access.prepare(updated.row);
      client = await connectMcp(anchor, updated.row.settings);
      const tools = await client.listTools({}, { timeout: updated.row.settings.startupTimeoutMs ?? 30000 });
      return { enabled: true, status: 'online', count: tools.tools.length };
    } catch (error) {
      return { enabled: true, status: mcpFailure(error) };
    } finally {
      await client?.close().catch(() => {});
      await access.onChange(false);
    }
  };
  let edits = Promise.resolve();
  access.edit = ({ name, settings, revision }, { actor, migrate, signal = AbortSignal.timeout(180000) } = {}) => {
    const edit = edits.then(async () => {
      const check = async policy => {
        const all = await entries();
        const previous = all.get(name);
        if (typeof name !== 'string' || !/^[A-Za-z0-9_-]{1,32}$/.test(name) || name.startsWith('official_') ||
            ['phone','web_search','peers','ask_dsh','dsh_go_mcp'].includes(name) ||
            (previous && previous.source !== 'mobile') || previous?.revision !== revision ||
            (!settings && !previous)) throw new Error('mcp-conflict');
        if (actor && previous && (previous.initialAgent !== actor || !previous.managedByAgent ||
            policy(previous).agents.length !== 1 || !policy(previous).agents.includes(actor))) throw new Error('mcp-denied');
        if (settings) {
          if (settings.web || !supported(settings)) throw new Error('mcp-invalid');
          for (const row of all.values()) {
            if (row.name === name || !row.settings || row.source === 'builtin') continue;
            if ((actor || row.source === 'mobile') && sameService(settings, row.settings, Boolean(actor))) throw new Error('mcp-duplicate');
          }
        }
        return previous;
      };
      await access.mutate(policy => serialize(() => check(policy)));
      const pkg = packageOf(settings);
      if (pkg) {
        try { await preparePackage(dir, pkg, signal); }
        catch (error) { await removePackage(dir, pkg, own); throw error; }
      }
      // Package downloads must not hold the lock used for immediate revocation.
      return access.mutate(policy => serialize(async () => {
        const previous = await check(policy);
        signal.throwIfAborted();
        const next = own.filter(row => row.name !== name);
        const row = settings && { ...entry(name, settings), revision: randomUUID(),
          initialAgent: actor ?? migrate?.agent, managedByAgent: Boolean(actor),
          ...(!actor && previous?.service && previous.settings.url === settings.url && { service: previous.service }) };
        if (row) next.push(row);
        // Store the new entry first. A failed native rewrite must not lose the original.
        await store(file, next);
        try { if (migrate) await migrate.remove(); }
        catch (error) { await store(file, own); throw error; }
        own = next;
        await access.release(name);
        if (previous?.service) await services.stop(name);
        const old = packageOf(previous?.settings);
        if (old) await removePackage(dir, old, next);
        return row;
      })).catch(async error => {
        if (pkg) await removePackage(dir, pkg, own);
        throw error;
      });
    });
    edits = edit.catch(() => {});
    return edit.then(async row => {
      if (!actor || actor === 'dsh') await access.onChange();
      return row;
    });
  };
  return access;
}

function sameService(a, b, strict) {
  const ap = packageOf(a), bp = packageOf(b);
  if (ap && bp) return ap.kind === bp.kind && ap.name === bp.name &&
    (strict || JSON.stringify([ap.args, a.env ?? {}]) === JSON.stringify([bp.args, b.env ?? {}]));
  if (a.url && b.url) return new URL(a.url).href === new URL(b.url).href &&
    (strict || JSON.stringify(a.headers ?? {}) === JSON.stringify(b.headers ?? {}));
  return a.command && a.command === b.command &&
    JSON.stringify([a.args ?? [], a.cwd, a.env ?? {}]) === JSON.stringify([b.args ?? [], b.cwd, b.env ?? {}]);
}
