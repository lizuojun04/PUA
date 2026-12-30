import { hostCommand, launchableFromFile, linkChallenge } from '../../login-process.js';
import { dirname, join } from 'node:path';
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

const browser = linkChallenge(['chat.z.ai']);
export const login = {
  view: { backend: 'zcode', method: 'browser', command: 'zcode login --oauth --no-browser', login: true },
  executable: ['zcode', 'ZCode'],
  resolve(options) {
    const sibling = options.overridePath && launchableFromFile(join(dirname(options.overridePath), 'zcode'));
    return sibling || hostCommand('zcode', 'ZCode', { ...options, overridePath: undefined });
  },
  args: ['login', '--oauth', '--no-browser'], stdin: 'ignore',
  challenge(output) {
    const found = browser(output);
    return found && { url: found.url };
  },
};
