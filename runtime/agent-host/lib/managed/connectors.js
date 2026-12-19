import { createRequire } from 'node:module';
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { officialConnectors } from './official.js';
import { adoptConnectors, connectorOptions, installConnector } from './connector-packages.js';

async function context(anchor, origin, dir) {
  const require = createRequire(anchor);
  const { Context } = await import(require.resolve('@deepseek-ai/cordis'));
  const ctx = new Context();
  const links = { [Symbol.for('dsh-go.official.cli')]: new Map(), [Symbol.for('dsh-go.official.mcp')]: new Map() };
  ctx.provide('mobileLinks', links);
  // There is no model or prompt here. Tools are published exclusively via McpAccess.
  const ignore = () => () => {};
  ctx.provide('tools', { register: ignore });
  ctx.provide('systemPrompt', { getSectionOrder: () => 0, getContextOrder: () => 0, section: ignore, context: ignore });
  ctx.provide('skills', { registerProvider(fn) {
    const provider = fn({ invalidate() {} });
    return () => provider?.dispose?.();
  } });
  ctx.provide('webServer', { getOrigin: origin });
  try {
    for (const name of ['subprocess-local','credentials-local','authorization','client-ui-connector-account',
      'cli-account','mcp-manager','mcp-account','upstream-skills']) {
      const sdk = await import(require.resolve('@deepseek-ai/dsh-' + name));
      await ctx.plugin(sdk.default, name === 'credentials-local' ? { path: join(dir, '.credentials.yaml') } : {});
    }
    return { ctx, tools: officialConnectors(ctx, links) };
  } catch (error) { await ctx.fiber.dispose(); throw error; }
}

// The app owns installations and account lifetimes. The persisted catalog is a
// discovery hint only. Every call checks the live account again after a cold start.
export async function mobileConnectors({ dir, anchor, origin, install = installConnector }) {
  const root = join(dir, 'connectors'), file = join(root, 'installed.json');
  let records;
  try { records = new Map(JSON.parse(await readFile(file, 'utf8'))); }
  catch (error) { if (error.code !== 'ENOENT') throw error; records = new Map(); }
  const mounted = new Map();
  let runtime, timer, busy = 0, tail = Promise.resolve();
  const serialize = fn => {
    const next = tail.then(fn);
    tail = next.catch(() => {});
    return next;
  };
  async function persist() {
    const temp = file + '.' + randomUUID();
    await writeFile(temp, JSON.stringify([...records]), { mode: 0o600, flag: 'wx' });
    await rename(temp, file);
  }
  const home = join(dir, '../..');
  if (dir === join(home, 'dsh-go/agents')) await adoptConnectors(home, root, records, persist);
  const accounts = () => runtime?.ctx.get('connectorAccounts').accounts;
  const account = id => [...accounts()?.values() ?? []].find(a => a.packageName === '@deepseek-ai/dsh-' + id);
  const close = async () => {
    clearTimeout(timer);
    mounted.clear();
    const current = runtime;
    runtime = null;
    await current?.ctx.fiber.dispose();
  };
  function idle() {
    clearTimeout(timer);
    timer = setTimeout(() => void serialize(() => {
      if (busy || [...accounts()?.values() ?? []].some(a => a.entry().operation)) return idle();
      return close();
    }), 300000);
    timer.unref();
  }
  async function mount(id) {
    if (mounted.has(id)) return;
    if (!runtime) {
      runtime = await context(anchor, origin, dir === join(home, 'dsh-go/agents') ? home : root);
      const registry = runtime.ctx.get('connectorAccounts');
      const changed = () => void serialize(refresh).catch(() => console.error('[agents] account update failed'));
      registry.listeners.add(changed);
      runtime.ctx.effect(() => () => registry.listeners.delete(changed));
    }
    idle();
    const mod = await import(pathToFileURL(join(root, id, 'lib/index.js')));
    const fiber = runtime.ctx.plugin(mod, await connectorOptions(anchor, root, id));
    await fiber;
    const current = account(id);
    if (!current) { await fiber.dispose(); throw new Error('connector-mount'); }
    mounted.set(id, fiber);
    current.refresh();
  }
  async function refresh() {
    if (!runtime) return;
    const rows = await runtime.tools.list();
    const changed = [];
    for (const id of mounted.keys()) {
      const record = records.get(id);
      const row = rows.find(r => r.name === 'official_' + id);
      if (row?.pending || record.version === row?.revision) continue;
      record.version = row?.revision;
      changed.push(id);
    }
    if (changed.length) {
      await persist();
      for (const id of changed) api.changed?.('official_' + id);
    }
  }
  const api = {
    rows() {
      return [...records].flatMap(([id, { enabled, version, instance }]) => enabled && version
        ? [{ name: 'official_' + id, source: 'official', dsh: false, available: true,
          revision: instance + '/' + version, settings: { id, version, instance } }] : []);
    },
    manage({ op, id, key, operation, requestId }) {
      return serialize(async () => {
        let result;
        const record = records.get(id);
        if (op === 'install' && !record) {
          await mkdir(root, { recursive: true, mode: 0o700 });
          await install(anchor, root, id);
          records.set(id, { instance: randomUUID(), enabled: true });
          try { await mount(id); await persist(); }
          catch (error) { records.delete(id); await mounted.get(id)?.dispose(); mounted.delete(id); throw error; }
        } else if (op === 'list' || op === 'install') {
          for (const [name, rec] of records) {
            if (rec.enabled) await mount(name).catch(() => {});
          }
        } else if (record && ['enable','disable','uninstall'].includes(op)) {
          if (op === 'enable') await mount(id);
          if (op === 'uninstall') records.delete(id);
          else records.set(id, { ...record, enabled: op === 'enable' });
          try { await persist(); } catch (error) { records.set(id, record); throw error; }
          api.changed?.('official_' + id);
          if (op !== 'enable') {
            await mounted.get(id)?.dispose();
            mounted.delete(id);
            if (!mounted.size) await close();
            if (op === 'uninstall') await rm(join(root, id), { recursive: true, force: true });
          }
        } else if (record?.enabled && ['start','cancel'].includes(op)) {
          await mount(id);
          const current = account(id);
          if (current.key !== key) throw new Error('connector-account');
          if (op === 'start') result = await current.start(operation);
          else await current.cancel(requestId);
        } else throw new Error('connector-unknown');
        await refresh();
        if (runtime) idle();
        return { result, installed: [...records].map(([id, rec]) => ({
          id, enabled: rec.enabled, account: rec.enabled ? account(id)?.entry() : undefined,
        })) };
      });
    },
    async request(request, signal) {
      const tools = await serialize(async () => {
        signal.throwIfAborted();
        const rec = records.get(request.id);
        if (!rec?.enabled || rec.instance !== request.instance || rec.version !== request.version) throw new Error('connector-unavailable');
        await mount(request.id);
        busy++;
        return runtime.tools;
      });
      try { return await tools.request(request, AbortSignal.any([signal, AbortSignal.timeout(60000)])); }
      finally { busy--; if (runtime) idle(); }
    },
    async callback(req, res) {
      const next = () => res.writeHead(404).end();
      if (!runtime) return next();
      const { ctx } = runtime;
      await ctx.waterfall(ctx.get('webServer'), 'webserver/request', req, res, next);
    },
    close: () => serialize(close),
  };
  return api;
}
