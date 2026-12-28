import { mkdtempSync } from 'node:fs';
import { rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { HostExtensions } from './host-extensions.js';
import { SharedAcp } from './shared-acp.js';
import { adapterPolicy } from './harness-policy.js';
import { AgentError } from './errors.js';
import { attachPresetAcpChannel } from './acp-env.js';
import { bundledPlugins, loadHostPlugins } from './harness-plugins.js';
export { loginOptions, multiProviderRoute } from './harness-policy.js';

export function presetCommand(spec, options) {
  const backendId = 'acp:' + spec.key;
  const { inbox, env, channelEnv, channels, gateway, module, root } = options;
  const policy = adapterPolicy(backendId);
  const resolveEnv = () => {
    const base = env();
    if (typeof module.fileChannelTokens !== 'function') return base;
    if (policy.presetEnv) return policy.presetEnv(base, { ...options, backendId });
    return policy.channelBinding && !policy.multiple ? { ...base, ...channelEnv() } : base;
  };
  const resolveArgs = args => {
    if (typeof module.fileChannelTokens !== 'function') return [...args];
    const channel = channels().resolveForBackend(backendId)?.channel;
    const endpoint = channel?.transport === 'gateway' ? gateway() : undefined;
    if (channel?.transport === 'gateway' && !endpoint) return [...args];
    return policy.resolveArgs(args, root, channel, endpoint, inbox?.());
  };
  return attachPresetAcpChannel(spec, { resolveEnv, ...(policy.resolveArgs && { resolveArgs }) });
}

export async function bundledHarnesses() {
  const module = await import('../vendor/agent-backends/agent-backends.mjs');
  const ACP_PRESETS = [...bundledPlugins.values()].filter(p => p.acp && !p.policy?.peer).map(p => p.acp);
  return { ...module, ACP_PRESETS, checkInstalledBeforeInstall: true };
}

export const phoneRuntime = () => Boolean(process.env.DSH_GO_RUNTIME_ROOT?.trim());

export class HarnessRegistry {
  extensions = new HostExtensions();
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
  needsDiscovery(id) {
    return !this.backends.has(id) && /^(?:acp:plugin-|plugin:)/.test(id);
  }
  policy(id) {
    return this.#policies.get(id) ?? adapterPolicy(id);
  }
  register(adapter, policy = adapter.policy) {
    if (this.backends.has(adapter.id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
    if (adapter.focus) adapter.onExtensionChange = this.changed;
    this.#policies.set(adapter.id, adapterPolicy(adapter.id, policy));
    this.backends.set(adapter.id, adapter);
  }
  async load(module, { root, peers, custom, preset, user, report }) {
    const specs = [...(module.ACP_PRESETS ?? [])];
    const entries = [];
    for (const plugin of bundledPlugins.values()) {
      const peer = plugin.policy?.peer;
      if (peer && peers && module.createAcpBackend && !this.backends.has(peer) && !peers.some(p => p.owns(peer + '/'))) {
        specs.push(plugin.acp);
      }
      if (plugin.native && module[plugin.native]) {
        this.policy(plugin.id).initialize?.(module, root);
        entries.push(module[plugin.native]);
      }
    }
    for (const spec of specs) entries.push(module.createAcpBackend(preset(spec)));
    for (const spec of custom) entries.push(module.createAcpBackend(user(spec)));
    const ids = new Set(this.backends.keys());
    for (const { id } of entries) {
      if (ids.has(id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
      ids.add(id);
    }
    for (const adapter of entries) this.register(adapter);
    const installs = await loadHostPlugins(root, {
      module, preset, extensions: this.extensions,
      register: (adapter, policy, scope) => this.register(scope.protect(adapter), scope.protect(policy)),
      report: report ?? ((dir, reason) => process.emitWarning(dir + ': ' + reason)),
    });
    this.module = installs.size ? Object.create(module, { installs: { value: installs } }) : module;
    return this.backends;
  }
  all() { return [...this.backends.values()]; }
  async dispose() {
    this.extensions.abort();
    await this.#pool.dispose();
    if (this.#inbox) await rm(this.#inbox, { recursive: true, force: true });
    try {
      await Promise.all(this.all().map(adapter => adapter.dispose?.()));
      for (const policy of this.#policies.values()) await policy.disposeModule?.(this.module);
    } finally { await this.extensions.close(); }
  }
}
