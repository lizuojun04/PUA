import { AgentError } from './errors.js';
import { bundledClaude, claudeSdkInstalledVersion, useInstalledClaudeSdk } from './claude-sdk.js';
import { agyApiKeyEnv, prepareChannelCredentials } from './api-keys.js';
import { attachPresetAcpChannel, resolveAcpChannelEnv, resolveDshArgs, resolveQwenArgs } from './acp-env.js';

const policies = new Map([
  ['claude', { command: 'claude', executable: 'CLAUDE_CODE_EXECUTABLE', hostLogin: 'claude login',
    loginInSession: false, managedLogin: true, component: true, locate: locateClaude,
    afterInstall: useInstalledClaudeSdk, afterRemove: module => module.useClaudeSdkModule(undefined, undefined) }],
  ['codex', { command: 'codex', executable: 'CODEX_EXECUTABLE', managedLogin: true }],
  ['acp:agy', { managedLogin: true, cacheLogin: true }],
  ['acp:pi', { managedLogin: true, loginInSession: false, multiple: true }],
]);
export const loginOptions = root => ({ bundledClaude: () => bundledClaude(root()) });
export function multiProviderRoute(channels, slug, slugOf) {
  const route = channels.resolvePiBySlug(slug, slugOf);
  if (!route) return null;
  const { channel, token, fallbacks } = route;
  return { backendId:'acp:pi', channel, token, fallbacks, nativeProtocol:'multi' };
}

function locateClaude(root, located, version) {
  const sdkVersion = claudeSdkInstalledVersion(root);
  if (located?.executablePath) return {
    installed: false, cliFound: true, status: sdkVersion ? 'checking' : 'needs-component',
    executablePath: located.executablePath, source: located.source ?? 'path', offPath: Boolean(located.offPath),
    ...(version ? { version } : {}),
  };
  if (!sdkVersion) return { installed: false, cliFound: false, status: 'not-installed' };
  const bundled = bundledClaude(root);
  return { installed: false, cliFound: Boolean(bundled), status: 'checking',
    ...(bundled ? { executablePath: bundled, source: 'native', offPath: false } : {}), version: sdkVersion };
}

export function presetCommand(spec, { inbox, env, channelEnv, channels, gateway, module, root, dataDir, debug }) {
  const backendId = 'acp:' + spec.key;
  const resolveEnv = () => {
    const base = env();
    if (typeof module.fileChannelTokens !== 'function') return base;
    if (spec.key === 'agy') {
      const keys = agyApiKeyEnv(module, dataDir(), debug);
      if (!Object.hasOwn(keys, 'GEMINI_API_KEY')) return base;
      const resolved = channels().resolveForBackend(backendId);
      if (!resolved) return { ...base, ...keys };
      const channel = resolved.channel;
      const gatewayEndpoint = channel.transport === 'gateway' ? gateway() : undefined;
      if (channel.transport === 'gateway' && !gatewayEndpoint) return base;
      return { ...base, ...resolveAcpChannelEnv({ dataRoot: root, backendId, channel, key: keys.GEMINI_API_KEY, gatewayEndpoint }) };
    }
    return ['gemini','opencode','kimi','zcode','qwen','dsh'].includes(spec.key) ? { ...base, ...channelEnv() } : base;
  };
  const resolveArgs = args => {
    if (typeof module.fileChannelTokens !== 'function') return [...args];
    const channel = channels().resolveForBackend(backendId)?.channel;
    const endpoint = channel?.transport === 'gateway' ? gateway() : undefined;
    if (channel?.transport === 'gateway' && !endpoint) return [...args];
    if (spec.key === 'dsh') {
      prepareChannelCredentials({ create: false });
      return resolveDshArgs(args, root, channel, endpoint, inbox?.());
    }
    return resolveQwenArgs(args, channel);
  };
  return attachPresetAcpChannel(spec, { resolveEnv, ...(['qwen', 'dsh'].includes(spec.key) && { resolveArgs }) });
}

export async function bundledHarnesses() {
  const module = await import('../vendor/agent-backends/agent-backends.mjs');
  return { ...module, ACP_PRESETS: [
    ...module.ACP_PRESETS,
    { key: 'kimi', label: 'Kimi Code', command: 'kimi', args: ['acp'] },
    { key: 'zcode', label: 'ZCode', command: 'zcode-acp', args: ['server'], env: { ZCODE_ACP_MODE: 'guarded' } },
  ] };
}

// The composition boundary. A standalone host can supply its own loader and
// register native adapters without loading the bundled CLI implementations.
export class HarnessRegistry {
  backends = new Map();
  constructor(adapters, changed) {
    this.changed = changed;
    for (const adapter of adapters) this.register(adapter);
  }
  policy(id) {
    return this.backends.get(id)?.policy ?? policies.get(id) ?? {};
  }
  register(adapter) {
    if (this.backends.has(adapter.id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
    if (adapter.focus) adapter.onExtensionChange = this.changed;
    this.backends.set(adapter.id, adapter);
  }
  async load(module, { root, peers, custom, preset, user }) {
    const specs = [...(module.ACP_PRESETS ?? [])];
    if (peers && module.createAcpBackend && !this.backends.has('dsh') && !peers.some(p => p.owns('dsh/'))) {
      specs.push({ key: 'dsh', label: 'DSH', command: 'dsh', args: ['--profile', 'acp'], versionArgs: ['--version'],
        hint: 'Install DSH: npm i -g @deepseek-ai/dsh' });
    }
    if (module.claudeBackend) useInstalledClaudeSdk(module, root);
    const entries = [
      ...[module.claudeBackend, module.codexBackend].filter(Boolean),
      ...specs.map(spec => module.createAcpBackend(preset(spec))),
      ...custom.map(spec => module.createAcpBackend(user(spec))),
    ];
    const ids = new Set(this.backends.keys());
    for (const { id } of entries) {
      if (ids.has(id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
      ids.add(id);
    }
    for (const adapter of entries) this.register(adapter);
    this.cleanup = () => module.closeAllCodexHubs?.();
    return this.backends;
  }
  all() { return [...this.backends.values()]; }
  async dispose() {
    await Promise.all(this.all().map(adapter => adapter.dispose?.()));
    await this.cleanup?.();
  }
}
