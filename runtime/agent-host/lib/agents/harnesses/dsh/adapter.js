import { controls, sessionDeletion } from './controls.js';
import { replayDsh } from './history.js';
import { join } from 'node:path';
import { dshHistory } from '../../dsh-history.js';
import { managedPrefix } from '../../managed-prefix.js';
import { CHANNEL_EFFORT_LEVELS } from '../../channels.js';
import { resolveDshArgs } from './channel.js';

const permissions = {
  fullAccess: { id: 'danger-full-access', description: 'Disable sandbox and approvals' },
  defaultModes: ['read-only', 'workspace-write'],
};

export const peerPolicy = {
  ...permissions,
  modeCommand: 'permissions',
  steer: true,
  modelId: label => 'pua/' + label, bundled: true,
};
export const policy = {
  ...permissions,
  modeCommand: 'permissions',
  acpExtension: controls,
  sessionDeletion,
  forkAnchor: (_, reply) => /^\d+$/.test(reply.anchor) ? { seq: Number(reply.anchor) } : { turn: reply.turn },
  nativePlugins: {
    prefix: ['plugin', '--profile', 'acp'],
    extraBin: managedPrefix && join(managedPrefix, 'pua-tools/pnpm/bin'),
    verbs: { list: ['list'], install: ['add', '{target}'], uninstall: ['remove', '{target}'] },
  },
  mcpDocument(raw, require) {
    const doc = require('yaml').parseDocument(raw);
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
  },
  mcpRemove({ doc }, raw, name, path, map) {
    const copy = doc.clone();
    if (copy.deleteIn(map ? [...path, name] : path)) return String(copy);
  },
  mcpSources({ add, home, env }) {
    const dsh = env.DSH_HOME || join(home, '.dsh');
    for (const root of [dsh, join(dsh, 'profiles/acp')])
      for (const name of ['cordis.yml', 'cordis.patch.yml']) add(join(root, name), null, 'yaml');
  },
  resolveArgs: resolveDshArgs,
  channelEffortLevels: CHANNEL_EFFORT_LEVELS, emptyEffort: true,
  environment: env => env.HTTPS_PROXY ? { ...env, ALL_PROXY: env.HTTPS_PROXY, all_proxy: env.HTTPS_PROXY } : env,
  modelId: label => JSON.stringify(['pua', label]),
  title: row => row.title?.source === 'fallback' ? '' : row.title?.text,
  summaries: dshHistory,
  history: replayDsh,
};
