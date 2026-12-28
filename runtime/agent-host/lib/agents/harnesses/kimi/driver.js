import { stripVTControlCharacters } from 'node:util';
import { AgentError } from '../../errors.js';
import { injectNodeDir } from '../../cli-env.js';

function kimiChallenge(output) {
  const text = stripVTControlCharacters(output);
  const match = /Kimi device login: (\S+)\s+[^\n]*enter code: ([\w-]+)\r?\n/.exec(text);
  if (!match) return undefined;
  const [, url, code] = match;
  if (!URL.canParse(url) || !url.startsWith('https://') || !/(^|\.)kimi\.(com|ai)$/.test(new URL(url).hostname)) return null;
  return { url, code };
}

async function acpLogout([command, ...args], env) {
  const { withAcpAgent } = await import('../../../vendor/agent-backends/agent-backends.mjs');
  try {
    await withAcpAgent({ command, args: [...args, 'acp'], env: injectNodeDir(env) }, { debug() {} },
      async (connection, init, signal) => {
        if (!init.agentCapabilities?.auth?.logout)
          throw new AgentError('unsupported', 'This version does not advertise ACP logout.');
        await connection.request('logout', {}, undefined, undefined, signal);
      });
    return { code: 0 };
  } catch (error) {
    if (error instanceof AgentError) throw error;
    throw new AgentError('auth-command-failed', 'ACP sign-out failed on this host.');
  }
}

export const login = {
  view: { backend: 'acp:kimi', method: 'device-code', command: 'kimi login', login: true },
  executable: ['kimi','Kimi Code'], args: ['login'], stdin: 'ignore', challenge: kimiChallenge,
  signOut: acpLogout,
};

export function environment({ isGateway, gatewayEndpoint, channel, primaryModel, extra, effectiveKey }) {
  const baseUrl = isGateway ? gatewayEndpoint.v1Url : channel.endpoints.openai;
  if (!primaryModel || !baseUrl) return {};
  return { ...extra, KIMI_MODEL_PROVIDER_TYPE: 'openai', KIMI_MODEL_NAME: primaryModel,
      KIMI_MODEL_BASE_URL: baseUrl, KIMI_MODEL_API_KEY: effectiveKey };
}
