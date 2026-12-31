import { MCP_MANAGER, userMcpName } from '../agents/mcp-names.js';
import { createHash, randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { packageOf, preparePackage, launchSettings, removePackage } from './mcp-packages.js';
import { LocalMcpServices, localEndpoint, profile } from './local-mcp.js';
import { McpAccess, connectMcp, supported, mcpFailure } from '../agents/mcp-access.js';
import { AgentError } from '../agents/errors.js';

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
  return { name, source, settings, available: true,
    revision: createHash('sha256').update(JSON.stringify([source, settings])).digest('hex') };
}

export async function mobileCatalog({ dir, phone, anchor, web, connectors }) {
  await mkdir(dir, { recursive: true, mode: 0o700 });
  const services = new LocalMcpServices();
  const cache = join(dir, 'adapter-mcp.json'), file = join(dir, 'mobile-mcp.json');
  let mirror = (await load(cache)).filter(row => row.source !== 'official'), own = await load(file);
  let tail = Promise.resolve();
  const serialize = fn => {
    const result = tail.then(fn);
    tail = result.catch(() => {});
    return result;
  };
  async function refreshSources(catalogs) {
    const rows = catalogs.some(Boolean) ? catalogs.filter(Boolean).flat() : null;
    if (rows && JSON.stringify(rows) !== JSON.stringify(mirror)) {
      await store(cache, rows);
      mirror = rows;
    }
  }
  async function entries() {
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
    for (const row of connectors?.rows() ?? []) all.set(row.name, { ...row, shareable: false });
    all.delete(MCP_MANAGER);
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
      listResources: (params, { signal }) => request('resources/list', params, signal),
      listResourceTemplates: (params, { signal }) => request('resources/templates/list', params, signal),
      readResource: (params, { signal }) => request('resources/read', params, signal),
      callTool: (params, { signal }) => request('tools/call', params, signal),
      close: () => lifetime.abort(),
    };
  });
  const policyFile = join(dir, 'mcp-agent-policy.json');
  const modes = ['off', 'ask', 'allow'];
  const policy = await load(policyFile);
  access.agentPolicy = { mode: modes.includes(policy.mode) ? policy.mode : 'ask', controller: new AbortController() };
  access.setAgentPolicy = mode => access.mutate(async () => {
    if (!modes.includes(mode)) throw new AgentError('mcp-invalid', 'Unknown MCP access policy');
    if (access.agentPolicy.mode !== mode) {
      await store(policyFile, { mode });
      access.agentPolicy.controller.abort();
      access.agentPolicy = { mode, controller: new AbortController() };
    }
    return { mode };
  });
  access.refreshSources = catalogs => serialize(() => refreshSources(catalogs));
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
        void services.ensure(row).catch(error => {
          if (error.name !== 'AbortError') console.error('[agents] local MCP startup:', mcpFailure(error));
        });
      } else await services.stop(row.name);
    }
  }
  access.restartServices = async () => {
    await Promise.all(own.filter(row => row.service).map(row => services.stop(row.name)));
    await restore();
  };
  access.restore = restore;
  access.shutdown = () => services.close();
  access.onChange = async () => {
    await restore();
    await access.changed?.();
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
      access.rememberTools(updated.row, tools);
      return { enabled: true, status: 'online', count: tools.tools.length };
    } catch (error) {
      return { enabled: true, status: mcpFailure(error) };
    } finally {
      await client?.close().catch(() => {});
    }
  };
  let edits = Promise.resolve();
  access.edit = ({ name, settings, revision }, { actor, migrate, signal = AbortSignal.timeout(180000) } = {}) => {
    const edit = edits.then(async () => {
      const check = async policy => {
        const all = await entries();
        const previous = all.get(name);
        if (!userMcpName(name) ||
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
      return access.mutate(policy => serialize(async () => {
        const previous = await check(policy);
        signal.throwIfAborted();
        const next = own.filter(row => row.name !== name);
        const row = settings && { ...entry(name, settings), revision: randomUUID(),
          initialAgent: actor ?? migrate?.agent, managedByAgent: Boolean(actor),
          ...(!actor && previous?.service && previous.settings.url === settings.url && { service: previous.service }) };
        if (row) next.push(row);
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
      await access.onChange();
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
