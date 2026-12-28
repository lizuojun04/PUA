import { isDeepStrictEqual } from 'node:util';
import { createRequire } from 'node:module';
import { homedir } from 'node:os';
import { existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { channelHomeDir } from '../agents/acp-env.js';

export function locations(dir, workspaces) {
  const home = homedir(), env = process.env;
  const channel = name => channelHomeDir(dir, 'acp:' + name);
  const files = new Map();
  const add = (agent, file, project, format = 'json') => {
    const path = resolve(file);
    if (!files.has(path)) files.set(path, { file: path, agent, project, format });
  };
  add('codex', join(env.CODEX_HOME || join(home, '.codex'), 'config.toml'), null, 'toml');
  add('claude', join(env.CLAUDE_CONFIG_DIR || home, '.claude.json'));
  for (const folder of ['config','antigravity','antigravity-cli'])
    add('acp:agy', join(home, '.gemini', folder, 'mcp_config.json'));
  add('acp:kimi', join(env.KIMI_SHARE_DIR || join(home, '.kimi'), 'mcp.json'));
  add('acp:qwen', join(home, '.qwen/settings.json'));
  add('acp:pi', join(env.PI_CODING_AGENT_DIR || join(home, '.pi/agent'), 'mcp.json'));
  const openCode = (folder, project) => {
    for (const name of ['opencode.json', 'opencode.jsonc']) add('acp:opencode', join(folder, name), project, 'jsonc');
  };
  openCode(join(env.XDG_CONFIG_HOME || join(home, '.config'), 'opencode'));
  if (env.OPENCODE_CONFIG) add('acp:opencode', env.OPENCODE_CONFIG, null, 'jsonc');
  if (env.OPENCODE_CONFIG_DIR) openCode(env.OPENCODE_CONFIG_DIR);
  openCode(channel('opencode'));
  openCode(join(channel('opencode'), 'config/opencode'));
  for (const root of [env.GEMINI_CLI_HOME || home, channel('gemini')])
    add('acp:gemini', join(root, '.gemini/settings.json'));
  for (const root of [env.ZCODE_HOME || join(home, '.zcode'), join(channel('zcode'), '.zcode')])
    for (const name of ['config.json','setting.json']) add('acp:zcode', join(root,'cli',name));
  const dsh = env.DSH_HOME || join(home, '.dsh');
  for (const root of [dsh, join(dsh, 'profiles/acp')])
    for (const name of ['cordis.yml','cordis.patch.yml']) add('acp:dsh', join(root, name), null, 'yaml');
  for (const cwd of workspaces) {
    const common = resolve(cwd, '.mcp.json');
    add('claude', common, cwd);
    files.get(common).sharedWith = ['acp:qwen'];
    add('acp:agy', join(cwd, '.agents/mcp_config.json'), cwd);
    add('acp:gemini', join(cwd,'.gemini/settings.json'), cwd);
    add('acp:qwen', join(cwd,'.qwen/settings.json'), cwd);
    add('acp:pi', join(cwd, '.pi/mcp.json'), cwd);
    for (const path of ['zcode.json','.zcode/config.json']) add('acp:zcode', join(cwd, path), cwd);
    let root = resolve(cwd);
    while (root !== dirname(root) && root !== home && !existsSync(join(root, '.git'))) root = dirname(root);
    const project = existsSync(join(root, '.git')) ? root : resolve(cwd);
    for (let folder = resolve(cwd); ; folder = dirname(folder)) {
      openCode(folder, folder);
      openCode(join(folder,'.opencode'), folder);
      add('codex', join(folder,'.codex/config.toml'), folder, 'toml');
      if (folder === project) break;
    }
  }
  return files.values();
}

const stringsOrComments = /"(?:\\.|[^"\\])*"|\/\/[^\n\r]*|\/\*[\s\S]*?\*\//g;
function cleanJsonc(raw) {
  return raw.replace(stringsOrComments, m => m[0] === '"' ? m : ' '.repeat(m.length))
    .replace(/"(?:\\.|[^"\\])*"|,(?=\s*[}\]])/g, m => m === ',' ? ' ' : m);
}

// Keep raw bytes outside the selected entry, including comments and unrelated
// numeric values. Only accept a deletion that parses as the expected object.
export function withoutJsonServer(raw, format, name, expected) {
  const source = format === 'jsonc' ? cleanJsonc(raw) : raw;
  const tokens = [...source.matchAll(/"(?:\\.|[^"\\])*"|[{}[\],:]|[^\s{}[\],:"]+/g)];
  for (let i = 0; i < tokens.length; ++i) {
    if (tokens[i][0] !== JSON.stringify(name) || tokens[i+1]?.[0] !== ':') continue;
    let depth = 0, j = i + 2;
    for (; j < tokens.length; ++j) {
      const s = tokens[j][0];
      if (s === '[' || s === '{') ++depth;
      if (s === ']' || s === '}') --depth;
      if (!depth) break;
    }
    let start = tokens[i].index, end = tokens[j].index + tokens[j][0].length;
    if (tokens[j+1]?.[0] === ',') end = tokens[j+1].index + 1;
    else if (tokens[i-1]?.[0] === ',') start = tokens[i-1].index;
    const next = raw.slice(0,start) + raw.slice(end);
    if (isDeepStrictEqual(JSON.parse(format === 'jsonc' ? cleanJsonc(next) : next), expected)) return next;
  }
}

export function readSource({ agent, format, project = null }, raw, anchor) {
  if (format === 'yaml') {
    const doc = createRequire(anchor)('yaml').parseDocument(raw);
    if (doc.errors.length) throw doc.errors[0];
    const tables = [];
    function visit(rows, base, disabled = false) {
      if (!Array.isArray(rows)) return;
      for (const [i, row] of rows.entries()) {
        if (!row) continue;
        const inactive = disabled || !!row.disabled;
        const path = [...base, i];
        if (row.name === '@deepseek-ai/dsh-mcp-manager/server' && row.config?.serverName) {
          const {serverName, ...settings} = row.config;
          tables.push({ table: { [serverName]: settings }, path, inactive });
        } else if (row.name === '@deepseek-ai/dsh-mcp-manager' || row.id === 'mcp') {
          tables.push({ table: row.config?.servers, path: [...path, 'config', 'servers'], map: true, inactive });
        }
        visit(row.insert, [...path, 'insert'], inactive);
      }
    }
    visit(doc.toJS(), []);
    return {doc, tables};
  }
  const parse = format === 'toml' ? createRequire(anchor)('smol-toml').parse : JSON.parse;
  const data = parse(format === 'jsonc' ? cleanJsonc(raw) : raw);
  const table = agent === 'codex' ? data?.mcp_servers : agent === 'acp:opencode' ? data?.mcp :
    agent === 'acp:zcode' ? data?.mcp?.servers : data?.mcpServers;
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw Error('mcp-invalid');
  const tables = [{ project, table }];
  if (agent === 'claude') {
    for (const [path, item] of Object.entries(data?.projects ?? {})) tables.push({ project: path, table: item?.mcpServers });
  }
  return {data, parse, tables};
}
