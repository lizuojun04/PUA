import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { ANTHROPIC_DEFAULT, GOOGLE_GEMINI_DEFAULT, OPENAI_DEFAULT, primaryModelOf, writeJson } from '../../channel-files.js';

const OPENCODE_PROTOCOLS = ['openai', 'anthropic', 'gemini', 'responses'];

function opencodeDirectTarget(channel) {
  const protocol = OPENCODE_PROTOCOLS.find(each => channel.endpoints?.[each] !== undefined);
  if (protocol === undefined) return undefined;
  const rawUrl = channel.endpoints[protocol];
  if (protocol === 'anthropic') {
    const base = rawUrl || ANTHROPIC_DEFAULT;
    return { npm: '@ai-sdk/anthropic', baseURL: base.endsWith('/v1') ? base : `${base}/v1` };
  }
  if (protocol === 'gemini') {
    return { npm: '@ai-sdk/google', baseURL: rawUrl || GOOGLE_GEMINI_DEFAULT };
  }
  return { npm: '@ai-sdk/openai-compatible', baseURL: rawUrl || OPENAI_DEFAULT };
}

function ensureOpenCodeConfig(dataRoot, channel, gatewayEndpoint, channelHomeDir) {
  const dir = channelHomeDir(dataRoot, 'acp:opencode');
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const providerId = `pua-${channel.id}`;
  const isGateway = Boolean(gatewayEndpoint);
  const target = isGateway
    ? { npm: '@ai-sdk/openai-compatible', baseURL: gatewayEndpoint.v1Url }
    : opencodeDirectTarget(channel);
  if (!target) return undefined;
  const primaryModel = primaryModelOf(channel);
  const modelList = channel.models?.length ? channel.models : (primaryModel ? [primaryModel] : []);
  const models = Object.fromEntries(modelList.map(id => [id, { name: id }]));
  const options = {
    baseURL: target.baseURL,
    apiKey: '{env:PUA_OPENCODE_API_KEY}',
    ...(!isGateway && channel.headers && Object.keys(channel.headers).length > 0 ? { headers: channel.headers } : {}),
  };
  const config = {
    $schema: 'https://opencode.ai/config.json',
    enabled_providers: [providerId],
    provider: {
      [providerId]: {
        npm: target.npm,
        name: channel.name,
        options,
        models,
      },
    },
    ...(primaryModel ? { model: `${providerId}/${primaryModel}` } : {}),
  };
  const file = join(dir, 'opencode.json');
  writeJson(file, config);
  return file;
}

export function sync({ dataRoot, backendId, channel, gatewayEndpoint, channelHomeDir, cleanChannelHome }) {
  if (!channel) return cleanChannelHome(dataRoot, backendId);
  if (channel.transport !== 'gateway' || gatewayEndpoint) ensureOpenCodeConfig(dataRoot, channel, gatewayEndpoint, channelHomeDir);
}

export function environment({ dataRoot, channel, gatewayEndpoint, channelHomeDir, extra, effectiveKey }) {
  const configFile = ensureOpenCodeConfig(dataRoot, channel, gatewayEndpoint, channelHomeDir);
  if (!configFile) return {};
  const home = join(dataRoot, 'backends', 'acp-opencode', 'custom');
  return {
    ...extra,
    XDG_DATA_HOME: join(home, 'data'),
    XDG_CONFIG_HOME: join(home, 'config'),
    XDG_STATE_HOME: join(home, 'state'),
    XDG_CACHE_HOME: join(home, 'cache'),
    OPENCODE_CONFIG_DIR: undefined,
    OPENCODE_CONFIG_CONTENT: undefined,
    OPENCODE_AUTH_CONTENT: undefined,
    OPENCODE_SERVER_PASSWORD: undefined,
    OPENCODE_SERVER_USERNAME: undefined,
    OPENCODE_CONFIG: configFile,
    PUA_OPENCODE_API_KEY: effectiveKey,
  };
}

export { native } from './native.js';
