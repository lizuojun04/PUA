import { join } from 'node:path';
import { dshReplay, steerDsh } from '../../dsh-steer.js';
import { dshHistory } from '../../dsh-history.js';
import { CHANNEL_EFFORT_LEVELS } from '../../channels.js';
import { resolveDshArgs } from '../../acp-env.js';

export const peerPolicy = {
  steer: true, defaultModes: ['default', 'bypassPermissions'],
  modelId: label => 'pua/' + label, bundled: true,
};
export const policy = {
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
