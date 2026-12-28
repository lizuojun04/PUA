import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { channelHomeDir } from '../../acp-env.js';
import { ANTHROPIC_DEFAULT, GOOGLE_GEMINI_DEFAULT, OPENAI_DEFAULT, primaryModelOf, writeJson, MODEL_APIS } from '../../channel-files.js';

export function resolveDshArgs(baseArgs, dataRoot, channel, gatewayEndpoint, dir) {
  if (channel?.transport === 'gateway' && !gatewayEndpoint) return [...baseArgs];
  const args = [...baseArgs];
  if (dir) {
    const control = join(dir, 'steer.yml');
    writeJson(control, [{ insert: [{ id: 'pua-steer', name: fileURLToPath(new URL('../../dsh-steer.js', import.meta.url)), config: { dir } }] }]);
    args.push('--patch', control);
  }
  if (!channel) return args;
  const { provider, model } = dshChannelProfile(channel, gatewayEndpoint);
  const file = join(channelHomeDir(dataRoot, 'acp:dsh'), 'channel.yml');
  writeJson(file, [
    { id: 'llm-pi-ai', config: { providers: { pua: provider } } },
    { id: 'acp', config: { provider: 'pua', model } },
    { id: 'agent-default-model', config: { provider: 'pua', model } },
  ]);
  return [...args, '--patch', file];
}

export function dshChannelProfile(channel, gatewayEndpoint) {
  const idOf = name => name.replace(/\[1m\]$/i, '');
  const model = idOf(primaryModelOf(channel));
  const protocol = gatewayEndpoint ? 'openai' : Object.keys(MODEL_APIS).find(p => channel.endpoints[p] !== undefined);
  const defaults = { anthropic: ANTHROPIC_DEFAULT, gemini: GOOGLE_GEMINI_DEFAULT };
  const baseURL = gatewayEndpoint?.v1Url || channel.endpoints[protocol] || defaults[protocol] || OPENAI_DEFAULT;
  const provider = {
    displayName: channel.name,
    defaultInput: ['text', 'image'],
    apiKeyEnv: 'PUA_DSH_API_KEY',
    api: MODEL_APIS[protocol],
    baseURL,
    models: [...new Set([model, ...channel.models.map(idOf)])].map(id => {
      const levels = channel.channelEfforts?.[id];
      if (!Array.isArray(levels)) return { id };
      return { id, reasoningEfforts: Object.fromEntries(levels.map(level => [level, level])),
        ...(protocol === 'openai' ? { compat: { supportsReasoningEffort: true } } : {}) };
    }),
  };
  return { provider, model };
}
