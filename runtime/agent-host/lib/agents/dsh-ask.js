import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const MCP_SCRIPT = fileURLToPath(new URL('./dsh-ask-mcp.js', import.meta.url));

export async function dshMcpServers(cwd, key) {
  const file = join(process.env.DSH_HOME?.trim() || join(homedir(), '.dsh'), 'pua', 'ask.json');
  let discovery;
  try { discovery = JSON.parse(await readFile(file, 'utf8')); } catch { return []; }
  const { url, token } = discovery ?? {};
  if (typeof url !== 'string' || !url || typeof token !== 'string' || !token) return [];
  return [{ name: 'dsh', command: process.execPath, args: [MCP_SCRIPT, file, key, cwd] }];
}
