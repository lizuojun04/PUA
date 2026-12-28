import { join } from 'node:path';
import { dshReplay, steerDsh } from '../../dsh-steer.js';
import { dshHistory } from '../../dsh-history.js';
import { CHANNEL_EFFORT_LEVELS } from '../../channels.js';
import { resolveDshArgs } from './channel.js';

export const peerPolicy = {
  steer: true, defaultModes: ['default', 'bypassPermissions'],
  modelId: label => 'pua/' + label, bundled: true,
};
export const policy = {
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
  history: async (events, id, inbox) => {
    if (!inbox || events.some(event => event.type === 'user.message')) return { events };
    const replay = await dshReplay(inbox, id);
    return { events: events.concat(replay.events), append: replay.append };
  },
  steerText: steerDsh,
};
