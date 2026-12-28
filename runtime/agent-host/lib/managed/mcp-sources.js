import { isDeepStrictEqual } from 'node:util';
import { createRequire } from 'node:module';
import { homedir } from 'node:os';
import { existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { bundledPlugins } from '../agents/harness-plugins.js';
import { adapterPolicy } from '../agents/harness-policy.js';
import { channelHomeDir } from '../agents/acp-env.js';

const sources = [...bundledPlugins.values()].sort((a, b) => a.scanOrder - b.scanOrder);

export function locations(dir, workspaces) {
  const home = homedir(), env = process.env;
  const files = new Map();
  const projects = new Set();
  for (const cwd of workspaces) {
    let root = resolve(cwd);
    while (root !== dirname(root) && root !== home && !existsSync(join(root, '.git'))) root = dirname(root);
    const project = existsSync(join(root, '.git')) ? root : resolve(cwd);
    for (let folder = resolve(cwd); ; folder = dirname(folder)) {
      projects.add(folder);
      if (folder === project) break;
    }
  }
  for (const { id: agent } of sources) {
    const add = (file, project, format = 'json') => {
      const path = resolve(file);
      if (!files.has(path)) files.set(path, { file: path, agent, project, format });
    };
    adapterPolicy(agent).mcpSources?.({ add, home, env, workspaces, projects, channel: channelHomeDir(dir, agent) });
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
  const policy = adapterPolicy(agent);
  if (policy.mcpDocument) return { ...policy.mcpDocument(raw, createRequire(anchor)), remove: policy.mcpRemove };
  const parse = format === 'toml' ? createRequire(anchor)('smol-toml').parse : JSON.parse;
  const data = parse(format === 'jsonc' ? cleanJsonc(raw) : raw);
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw Error('mcp-invalid');
  const tables = policy.mcpTables?.(data, project) ?? [{ project, table: data.mcpServers }];
  return { data, parse, tables, remove: policy.mcpRemove };
}
