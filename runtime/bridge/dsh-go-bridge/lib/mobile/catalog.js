import { createHash, randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { PeerServer } from '../agents/peer-server.js';
import { McpAccess, connectMcp, supported } from '../agents/mcp-access.js';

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

export async function mobileCatalog({ dir, engine, phone, anchor, web }) {
  await mkdir(dir, { recursive: true, mode: 0o700 });
  const cache = join(dir, 'dsh-mcp.json'), file = join(dir, 'mobile-mcp.json');
  let mirror = await load(cache), own = await load(file);
  let tail = Promise.resolve();
  const serialize = fn => {
    const result = tail.then(fn);
    tail = result.catch(() => {});
    return result;
  };
  async function entries() {
    const rows = await engine.catalog();
    if (rows) {
      for (const row of rows) {
        if (!row.pending) continue;
        const cached = mirror.find(old => old.source === 'official' && old.name === row.name);
        if (cached) Object.assign(row, cached);
        delete row.pending;
      }
    }
    if (rows && JSON.stringify(rows) !== JSON.stringify(mirror)) {
      await store(cache, rows);
      mirror = rows;
    }
    const all = new Map(mirror.map(row => [row.name, row]));
    for (const row of own) {
      if (all.has(row.name)) all.set(row.name, { ...row, available: false });
      else all.set(row.name, row);
    }
    all.set('peers', entry('peers', {}, 'builtin'));
    if (phone) all.set('phone', entry('phone', phone, 'builtin'));
    if (web.key) all.set('web_search', entry('web_search', { web: true }, 'builtin'));
    return all;
  }
  const access = new McpAccess(dir, () => serialize(entries), async (settings, source) => {
    if (source !== 'official') return settings.web ? web.connect() : connectMcp(anchor, settings);
    const lifetime = new AbortController();
    const request = (method, params, signal) => engine.official({ ...settings, method, params },
      AbortSignal.any([signal, lifetime.signal]));
    return {
      listTools: (params, { signal }) => request('tools/list', params, signal),
      callTool: (params, { signal }) => request('tools/call', params, signal),
      close: () => lifetime.abort(),
    };
  });
  access.restrictPeers = true;
  const relay = new PeerServer(null, dir, 'dsh-relay');
  let loan, sync = Promise.resolve();
  access.detach = () => { loan?.end(); loan = null; };
  access.shutdown = () => { access.detach(); return relay.close(); };
  access.onChange = () => {
    const changed = sync.then(async () => {
      access.detach();
      if (!engine.endpoint) return;
      loan = await relay.lend(access, 'dsh');
      const servers = loan.servers.map(server => server.name === 'phone' ? { name: 'phone', ...phone } : server);
      await engine.register(servers, Boolean(loan.server));
    });
    sync = changed.catch(() => {});
    return changed;
  };
  access.edit = ({ name, settings, revision }) => serialize(async () => {
    const all = await entries();
    const previous = all.get(name);
    if (!/^[A-Za-z0-9_-]{1,32}$/.test(name) || (settings && name.startsWith('official_')) || ['phone','web_search','peers','ask_dsh'].includes(name) ||
        (previous && previous.source !== 'mobile') || previous?.revision !== revision) throw new Error('mcp-conflict');
    const next = own.filter(row => row.name !== name);
    if (settings) {
      if (settings.web || !supported(settings)) throw new Error('mcp-invalid');
      next.push({ ...entry(name, settings), revision: randomUUID() });
    }
    await store(file, next);
    own = next;
    await access.close();
  }).then(() => access.onChange());
  return access;
}
