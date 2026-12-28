import { join } from 'node:path';
import { rmSync } from 'node:fs';
import { writeJson } from '../../channel-files.js';

export function sync({ dataRoot, backendId, channelHomeDir }) {
  rmSync(join(channelHomeDir(dataRoot, backendId), '.zcode', 'v2', 'provider_config.json'), { force: true });
}

export function environment({ isGateway, gatewayEndpoint, channel, primaryModel, extra, effectiveKey, backendId, dataRoot, channelHomeDir }) {
  const baseUrl = isGateway ? gatewayEndpoint.v1Url : channel.endpoints.openai;
  if (!primaryModel || !baseUrl) return {};
  const home = join(channelHomeDir(dataRoot, backendId), '.zcode');
  const providerId = 'pua';
  const config = {
    group: 'standard-personal',
    access: { type: 'api-key', apiKey: effectiveKey },
    api: { type: 'openai-chat-completions', baseUrl },
    personalModelIds: [...new Set([primaryModel, ...channel.models])],
  };
  writeJson(join(home, 'v2', 'provider_config.json'), { schemaVersion: 1, config: {
    providerConfigRules: { providerRules: [{ providerId, providerName: channel.name, config }] },
    modelConfigRules: { providerModelRules: [], manualProviderModelRules: [] },
    defaultModelSelection: { providerId, modelId: primaryModel },
  } });
  return { ...extra, ZCODE_HOME: home };
}
