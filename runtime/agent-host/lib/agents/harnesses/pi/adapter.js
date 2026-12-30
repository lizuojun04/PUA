import { panels } from './panels.js';
import { piBackend } from './rpc.js';
import { credentialsDir } from '../../pua-home.js';
import { createHash } from 'node:crypto';
import { dirname, join, resolve } from 'node:path';
import { expandTilde, readJsonQuiet, isRecord, readTextQuiet } from '../../oauth-files.js';

export function multiProviderRoute(channels, slug, slugOf) {
  const route = channels.resolveProviderBySlug('pi', slug, slugOf);
  if (!route) return null;
  const { channel, token, fallbacks } = route;
  return { backendId:'pi', channel, token, fallbacks, nativeProtocol:'multi' };
}

export const policy = {
  fullAccess: { fixed: true, description: 'Tools run with process permissions. Extensions can still ask.' },
  createBackend: piBackend, panels,
  nativePlugins: { program: 'pi', prefix: [], verbs: {
    list: ['list'], install: ['install', '{target}'], uninstall: ['remove', '{target}'],
  } },
  mcpSources({ add, home, env, workspaces }) {
    add(join(env.PI_CODING_AGENT_DIR || join(home, '.pi/agent'), 'mcp.json'));
    for (const cwd of workspaces) add(join(cwd, '.pi/mcp.json'), cwd);
  },
  detectOAuth: detectPi,
};

function detectPiBackedUpProviders(dataDir) {
  if (!dataDir) return [];
  const root = dirname(dirname(dataDir));
  const credsText = readTextQuiet(join(credentialsDir(root), '.credentials.yaml'));
  if (!credsText) return [];
  const scope = createHash('sha256').update(resolve(root)).digest('hex').slice(0, 8).toUpperCase();
  const re = new RegExp(`^[ \\t]+["']?CHANNEL_PUA_${scope}_PI_OAUTH_BACKUP_([A-Z0-9_]+)_TOKEN["']?[ \\t]*:[ \\t]*\\S`, 'gm');
  const providers = [];
  for (const match of credsText.matchAll(re)) providers.push(match[1].toLowerCase());
  return providers;
}

function detectPi(env, home, dataDir) {
  const configured = expandTilde(env.PI_CODING_AGENT_DIR?.trim(), home);
  const agentDir = configured || join(home, '.pi', 'agent');
  const auth = readJsonQuiet(join(agentDir, 'auth.json'), { jsonc: true }) ?? {};
  const providers = new Set(detectPiBackedUpProviders(dataDir));
  for (const [provider, entry] of Object.entries(auth)) {
    if (entry === 'oauth' || (isRecord(entry) && entry.type === 'oauth')) providers.add(provider);
  }
  if (providers.size > 0) return { status: 'ok', detail: [...providers].sort().join(',') };
  return { status: 'missing' };
}
