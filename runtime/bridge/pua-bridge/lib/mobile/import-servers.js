import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { lstat, mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { homedir } from 'node:os';
import { basename, join } from 'node:path';
import { isDeepStrictEqual } from 'node:util';
import { supported } from '../agents/mcp-access.js';
import { channelHomeDir } from '../agents/acp-env.js';

const key = randomBytes(32);
const digest = value => createHmac('sha256', key).update(JSON.stringify(value)).digest('hex');

function locations(dir, workspaces) {
  const home = homedir(), channel = name => channelHomeDir(dir, 'acp:' + name);
  const files = [
    ['codex', join(process.env.CODEX_HOME || join(home, '.codex'), 'config.toml')],
    ['claude', join(process.env.CLAUDE_CONFIG_DIR || home, '.claude.json')],
    ['acp:agy', join(home, '.gemini/antigravity/mcp_config.json')],
    ['acp:agy', join(home, '.gemini/antigravity-cli/mcp_config.json')],
    ['acp:kimi', join(home, '.kimi/mcp.json')],
    ['acp:qwen', join(home, '.qwen/settings.json')],
    ['acp:pi', join(home, '.pi/agent/mcp.json')],
    ['acp:opencode', join(home, '.config/opencode/opencode.json')],
    ['acp:opencode', join(channel('opencode'), 'opencode.json')],
  ];
  for (const root of [home, channel('gemini')]) files.push(['acp:gemini', join(root, '.gemini/settings.json')]);
  for (const root of [home, channel('zcode')]) files.push(['acp:zcode', join(root, '.zcode/cli/setting.json')]);
  for (const cwd of workspaces) {
    for (const [agent, path] of [['claude','.mcp.json'],['codex','.codex/config.toml'],['acp:gemini','.gemini/settings.json'],
      ['acp:qwen','.qwen/settings.json'],['acp:opencode','opencode.json'],['acp:zcode','zcode.json'],['acp:zcode','.zcode/config.json']]) {
      files.push([agent, join(cwd, path)]);
    }
  }
  return new Map(files.map(([agent, path]) => [path, agent]));
}

function convert(item) {
  if (!item || typeof item !== 'object' || item.enabled === false || item.disabled ||
      Object.keys(item).some(k => !['type','transport','command','args','env','environment','cwd','url','httpUrl',
        'headers','http_headers','enabled','disabled'].includes(k))) return;
  const type = item.type ?? item.transport;
  const map = value => !value || (typeof value === 'object' && !Array.isArray(value));
  let settings;
  if (item.command && !item.url && !item.httpUrl && [undefined,'local','stdio'].includes(type)) {
    const [command, ...args] = Array.isArray(item.command) ? item.command : [item.command];
    const env = item.env ?? item.environment;
    if (!Array.isArray(item.args ?? []) || !map(env)) return;
    settings = { transport: 'stdio', command, args: [...args, ...item.args ?? []],
      ...(item.cwd && { cwd: item.cwd }), ...(env && { env: { ...env } }) };
  } else if (!item.command && [undefined,'http','remote','streamable-http'].includes(type)) {
    const headers = item.headers ?? item.http_headers;
    if (!map(headers)) return;
    settings = { transport: 'streamable-http', url: item.url ?? item.httpUrl, ...(headers && { headers: { ...headers } }) };
  }
  if (settings && supported(settings)) return settings;
}

// Keep comments and unrelated sections. Refuse inline tables and ambiguous edits.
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

// Preview IDs bind the complete original bytes and location. No credentials,
// command arguments or client-supplied paths cross the preview boundary.
export async function importServers({ dir, anchor, access, workspaces = new Set([process.cwd()]) }, pick) {
  const { servers } = await access.list();
  const managed = await access.managed();
  const found = [];
  for (const [file, agent] of locations(dir, workspaces)) {
    let raw, data, parse;
    try {
      if (!(await lstat(file)).isFile()) continue;
      raw = await readFile(file, 'utf8');
      parse = agent === 'codex' ? createRequire(anchor)('smol-toml').parse : JSON.parse;
      data = parse(raw);
    } catch (error) {
      if (error.code !== 'ENOENT') found.push({ file, agent, status: 'unreadable' });
      continue;
    }
    const tables = [[null, agent === 'codex' ? data?.mcp_servers : agent === 'acp:opencode' ? data?.mcp :
      agent === 'acp:zcode' ? data?.mcp?.servers : data?.mcpServers]];
    if (agent === 'claude') {
      for (const [path, project] of Object.entries(data?.projects ?? {})) tables.push([path, project?.mcpServers]);
    }
    for (const [project, table] of tables) {
      for (const [name, item] of Object.entries(table ?? {})) {
        const settings = convert(item);
        const match = settings && managed.find(row => isDeepStrictEqual(row.settings, settings));
        const existing = servers.find(row => row.name === (match?.name ?? name));
        const id = digest([file, raw, project, name, existing?.version]);
        if (pick && pick !== id) continue;
        let text;
        if (settings && /^[a-zA-Z0-9_-]{1,32}$/.test(name) && !/^(?:official_|(?:peers|phone|web_search|ask_dsh|dsh_go_mcp)$)/.test(name)) {
          if (agent === 'codex') {
            try { text = withoutTomlServer(parse, raw, name); } catch { /* Unsupported TOML layout. */ }
          } else {
            delete table[name];
            text = JSON.stringify(data, null, 2) + '\n';
            table[name] = item;
          }
        }
        const merge = match && existing?.available && existing.revision === match.revision;
        const status = text == null ? 'unsupported' : existing && !merge ? 'conflict' : 'ready';
        if (pick) {
          if (status !== 'ready') throw new Error('mcp-conflict');
          const remove = () => replace(dir, file, raw, text);
          if (merge) {
            await access.save({ ...existing, agents: [...existing.agents, agent] }, remove);
            return { name: existing.name };
          }
          await access.edit({ name, settings }, { migrate: { agent, remove } });
          return { name };
        }
        const target = settings?.command ?? (URL.canParse(settings?.url) ? new URL(settings.url).hostname : undefined);
        found.push({ id, name, agent, file, project, target, status, merge: merge ? match.name : undefined });
      }
    }
  }
  if (pick) throw new Error('mcp-conflict');
  return { found };
}
