import { userMcpName } from '../agents/mcp-names.js';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { lstat, stat, mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { basename, join, resolve } from 'node:path';
import { isDeepStrictEqual } from 'node:util';
import { supported } from '../agents/mcp-access.js';
import { locations, readSource, withoutJsonServer } from './mcp-sources.js';

const key = randomBytes(32);
const digest = value => createHmac('sha256', key).update(JSON.stringify(value)).digest('hex');

function convert(item, agent, project) {
  if (!item || typeof item !== 'object' || item.enabled === false || item.disabled ||
      Object.keys(item).some(k => !['type','transport','command','args','env','environment','cwd','url','httpUrl','serverUrl',
        'headers','http_headers','enabled','disabled'].includes(k))) return;
  const type = item.type ?? item.transport;
  const url = item.serverUrl ?? item.httpUrl ?? item.url;
  if (item.serverUrl && agent && agent !== 'acp:agy' || item.httpUrl && agent === 'acp:agy') return;
  if (item.url && ['acp:gemini','acp:qwen'].includes(agent) && !type) return; // Legacy SSE
  if (item.cwd && typeof item.cwd !== 'string') return;
  if (item.command && typeof item.command !== 'string' && !Array.isArray(item.command)) return;
  if (url != null) {
    if (typeof url !== 'string' || !URL.canParse(url) || /\{(?:env|file):/.test(url)) return;
    const endpoint = new URL(url);
    if (endpoint.username || endpoint.password) return;
  }
  const map = value => !value || (typeof value === 'object' && !Array.isArray(value));
  let settings;
  if (item.command && !url && [undefined,'local','stdio'].includes(type)) {
    const [command, ...args] = Array.isArray(item.command) ? item.command : [item.command];
    const env = item.env ?? item.environment;
    if (!Array.isArray(item.args ?? []) || !map(env)) return;
    settings = { transport: 'stdio', command, args: [...args, ...item.args ?? []],
      ...(item.cwd && { cwd: project ? resolve(project, item.cwd) : item.cwd }), ...(env && { env: { ...env } }) };
  } else if (!item.command && [undefined,'http','remote','streamable-http'].includes(type)) {
    const headers = item.headers ?? item.http_headers;
    if (!map(headers)) return;
    settings = { transport: 'streamable-http', url, ...(headers && { headers: { ...headers } }) };
  }
  if (settings && supported(settings) && !/\{(?:env|file):/.test(JSON.stringify(settings))) return settings;
}

export function parseMcpJson(data) {
  const rows = Object.entries(data?.mcpServers ?? data ?? {});
  const [name, item] = rows[0] ?? [];
  const settings = rows.length === 1 && convert(item);
  if (!settings) throw Error('mcp-invalid');
  return {name, settings};
}

function withoutTomlServer(parse, raw, name) {
  let remove = false;
  const next = raw.split(/(?<=\n)/).filter(line => {
    if (/^\s*\[/.test(line)) {
      const header = line.match(/^\s*\[\s*mcp_servers\s*\.\s*["']?([\w-]+)["']?\s*[.\]]/);
      remove = header?.[1] === name;
    }
    return !remove;
  }).join('');
  const expected = parse(raw);
  delete expected.mcp_servers[name];
  const actual = parse(next);
  actual.mcp_servers ??= Object.create(null);
  if (isDeepStrictEqual(expected, actual)) return next;
}

async function replace(dir, path, raw, text) {
  const folder = join(dir, 'mcp-backups');
  await mkdir(folder, { recursive: true, mode: 0o700 });
  const temp = path + '.' + randomUUID();
  try {
    await writeFile(temp, text, { mode: 0o600, flag: 'wx' });
    if (!(await lstat(path)).isFile() || await readFile(path, 'utf8') !== raw) throw new Error('mcp-conflict');
    await writeFile(join(folder, basename(path) + '.' + randomUUID()), raw, { mode: 0o600, flag: 'wx' });
    await rename(temp, path);
  } finally { await rm(temp, { force: true }); }
}

export async function importServers({ dir, anchor, access, workspaces = new Set([process.cwd()]) }, pick, grant) {
  const { servers } = await access.list();
  const managed = await access.managed();
  const found = [], sources = [];
  for (const source of locations(dir, workspaces)) {
    const { file, agent, format, sharedWith } = source;
    let raw, parsed, linked;
    try {
      const meta = await lstat(file);
      linked = meta.isSymbolicLink();
      if (!(linked ? await stat(file) : meta).isFile()) throw Error('not a file');
      raw = await readFile(file, 'utf8');
      parsed = raw.trim() ? readSource(source, raw, anchor) : { tables: [] };
    } catch (error) {
      const missing = !linked && error.code === 'ENOENT';
      sources.push({ file, agent, status: missing ? 'missing' : 'unreadable' });
      if (!missing) found.push({ file, agent, status: 'unreadable' });
      continue;
    }
    const before = found.length;
    for (const { project, table, path, map, inactive } of parsed.tables) {
      if (table == null) continue;
      if (typeof table !== 'object' || Array.isArray(table)) {
        found.push({ file, agent, status: 'unreadable' });
        continue;
      }
      for (const [name, item] of Object.entries(table)) {
        const settings = !inactive && convert(item, agent, project);
        const match = settings && managed.find(row => isDeepStrictEqual(row.settings, settings));
        const existing = servers.find(row => row.name === (match?.name ?? name));
        const id = digest([file, raw, project, path, name, existing?.version]);
        if (pick && pick !== id) continue;
        let text;
        if (!linked && settings && userMcpName(name)) {
          try {
            if (format === 'toml') text = withoutTomlServer(parsed.parse, raw, name);
            else if (format === 'yaml') {
              const copy = parsed.doc.clone();
              if (copy.deleteIn(map ? [...path, name] : path)) text = String(copy);
            } else {
              delete table[name];
              text = withoutJsonServer(raw, format, name, parsed.data);
            }
          } catch { /* A configuration we cannot round-trip remains native. */ }
          finally { table[name] = item; }
        }
        const merge = match && existing?.available && existing.revision === match.revision;
        const status = text == null ? 'unsupported' : existing && !merge ? 'conflict' : 'ready';
        if (pick) {
          if (status !== 'ready') throw new Error('mcp-conflict');
          const targetAgent = grant ?? agent;
          if (targetAgent !== agent && !sharedWith?.includes(targetAgent)) throw Error('mcp-conflict');
          const remove = () => replace(dir, file, raw, text);
          if (merge) {
            await access.save({ ...existing, agents: [...new Set([...existing.agents, targetAgent])] }, remove);
            return { name: existing.name };
          }
          await access.edit({ name, settings }, { migrate: { agent: targetAgent, remove } });
          return { name };
        }
        const target = settings?.url ? new URL(settings.url).hostname :
          settings?.command && !/\s/.test(settings.command) ? basename(settings.command) : undefined;
        const reason = linked ? 'symlink' : inactive || item?.disabled || item?.enabled === false ? 'disabled' : undefined;
        found.push({ id, name, agent, sharedWith, file, project, target, transport: settings?.transport,
          status, reason, merge: merge ? match.name : undefined });
      }
    }
    const entries = found.slice(before);
    const status = entries.some(row => row.status === 'unreadable') ? 'unreadable' : entries.length ? 'found' : 'empty';
    sources.push({ file, agent, count: entries.length, status });
  }
  if (pick) throw new Error('mcp-conflict');
  return { found, sources };
}
