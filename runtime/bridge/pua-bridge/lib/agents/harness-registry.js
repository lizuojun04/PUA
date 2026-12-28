import { mkdtempSync } from 'node:fs';
import { rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { SharedAcp } from './shared-acp.js';
import { adapterPolicy } from './harness-policy.js';
import { AgentError } from './errors.js';
import { bundledClaude, claudeSdkInstalledVersion, useInstalledClaudeSdk } from './claude-sdk.js';
import { agyApiKeyEnv } from './api-keys.js';
import { attachPresetAcpChannel, resolveAcpChannelEnv, resolveDshArgs } from './acp-env.js';

const policies = new Map([
  ['claude', { command: 'claude', executable: 'CLAUDE_CODE_EXECUTABLE', hostLogin: 'claude login',
    loginInSession: false, managedLogin: true, logout: 'account', logoutNotice: 'sharedSecrets', component: true, locate: locateClaude,
    afterInstall: useInstalledClaudeSdk, afterRemove: module => module.useClaudeSdkModule(undefined, undefined) }],
  ['codex', { command: 'codex', executable: 'CODEX_EXECUTABLE', managedLogin: true, logout: 'account' }],
  ['acp:agy', { managedLogin: true, logout: 'account', cacheLogin: true }],
  ['acp:pi', { managedLogin: true, logout: 'provider', loginInSession: false, multiple: true }],
  ['acp:opencode', { logout: 'provider', loginHint: 'opencode auth login' }],
  ['acp:kimi', { managedLogin: true, logout: 'account' }],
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
    return ['opencode','kimi','zcode','dsh'].includes(spec.key) ? { ...base, ...channelEnv() } : base;
  };
  const resolveArgs = args => {
    if (typeof module.fileChannelTokens !== 'function') return [...args];
    const channel = channels().resolveForBackend(backendId)?.channel;
    const endpoint = channel?.transport === 'gateway' ? gateway() : undefined;
    if (channel?.transport === 'gateway' && !endpoint) return [...args];
    return resolveDshArgs(args, root, channel, endpoint, inbox?.());
  };
  return attachPresetAcpChannel(spec, { resolveEnv, ...(spec.key === 'dsh' && { resolveArgs }) });
}

export async function bundledHarnesses() {
  const module = await import('../vendor/agent-backends/agent-backends.mjs');
  return { ...module, ACP_PRESETS: [
    ...module.ACP_PRESETS,
    { key: 'kimi', label: 'Kimi Code', command: 'kimi', args: ['acp'] },
    { key: 'zcode', label: 'ZCode', command: 'zcode-acp', args: ['server'], env: { ZCODE_ACP_MODE: 'guarded' } },
  ] };
}

export const vendorReady = module => Boolean(module?.acquireCodexHub);
export const phoneRuntime = () => Boolean(process.env.DSH_GO_RUNTIME_ROOT?.trim());

export class HarnessRegistry {
  backends = new Map();
  #policies = new Map();
  #pool = new SharedAcp();
  #inbox;

  preset(spec, options) {
    return presetCommand(spec, {
      ...options,
      inbox: () => process.platform === 'linux' ? this.#inbox ??= mkdtempSync(join(tmpdir(), 'pua-')) : undefined,
    });
  }
  normalize(id, events) {
    const { startupDiagnostic } = this.policy(id);
    if (!startupDiagnostic) return events;
    return events.map(event => event.type === 'notice' && event.level === 'warning' && startupDiagnostic(event)
      ? { ...event, diagnostic: true } : event);
  }
  async history(id, sessionId, events) {
    const { history } = this.policy(id);
    return history ? history(events, sessionId, this.#inbox) : { events };
  }
  delivery(id, capabilities) {
    const policy = this.policy(id);
    const direct = capabilities.steer ?? policy.steer;
    const steerText = capabilities.steer !== false && policy.steerText && this.#inbox
      ? policy.steerText.bind(null, this.#inbox) : undefined;
    return { direct, steerText, images: capabilities.steerImages ?? direct };
  }

  launch(id, options) {
    return this.policy(id).launch?.({ id, shared: this.#pool, ...options });
  }
  async resting(id) {
    await this.#pool.resting(id);
  }
  async stop(id) {
    const { stop } = this.policy(id);
    if (stop) await stop(this.module);
    else await this.#pool.stop(id);
  }
  constructor(adapters, changed) {
    this.changed = changed;
    for (const adapter of adapters) this.register(adapter);
  }
  policy(id) {
    return this.#policies.get(id) ?? adapterPolicy(id, policies.get(id));
  }
  register(adapter) {
    if (this.backends.has(adapter.id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
    if (adapter.focus) adapter.onExtensionChange = this.changed;
    this.#policies.set(adapter.id, adapterPolicy(adapter.id, { ...policies.get(adapter.id), ...adapter.policy }));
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
    this.module = module;
    return this.backends;
  }
  all() { return [...this.backends.values()]; }
  async dispose() {
    await this.#pool.dispose();
    if (this.#inbox) await rm(this.#inbox, { recursive: true, force: true });
    await Promise.all(this.all().map(adapter => adapter.dispose?.()));
    await this.module?.closeAllCodexHubs?.();
  }
}
