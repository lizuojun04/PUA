import { HostExtensions } from './host-extensions.js';
import { SharedAcp } from './shared-acp.js';
import { adapterPolicy } from './harness-policy.js';
import { AgentError } from './errors.js';
import { attachPresetAcpChannel } from './acp-env.js';
import { bundledPlugins, loadHostPlugins } from './harness-plugins.js';
export { loginOptions, multiProviderRoute } from './harness-policy.js';

export function presetCommand(spec, options) {
  const backendId = spec.key;
  const { env, channelEnv, channels, gateway, module, root } = options;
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
    return policy.resolveArgs(args, root, channel, endpoint);
  };
  return attachPresetAcpChannel(spec, { resolveEnv, ...(policy.resolveArgs && { resolveArgs }) });
}

export async function bundledHarnesses() {
  const module = await import('../vendor/agent-backends/agent-backends.mjs');
  const ACP_PRESETS = [...bundledPlugins.values()].filter(p => p.acp && !p.policy?.peer).map(p => p.acp);
  const drivers = {};
  for (const { id, native } of bundledPlugins.values()) {
    const { createBackend } = adapterPolicy(id);
    if (native && createBackend) drivers[native] = createBackend({ module, id });
  }
  return { ...module, ...drivers, ACP_PRESETS, checkInstalledBeforeInstall: true };
}

export const phoneRuntime = () => Boolean(process.env.DSH_GO_RUNTIME_ROOT?.trim());

export class HarnessRegistry {
  extensions = new HostExtensions();
  backends = new Map();
  #policies = new Map();
  #pool = new SharedAcp();

  preset(spec, options) {
    return presetCommand(spec, options);
  }
  normalize(id, events) {
    const { startupDiagnostic, events: registry } = this.policy(id);
    return events.map(event => {
      const kind = event.nativeKind ?? event.nativeType ?? event.type;
      const card = Object.hasOwn(registry ?? {}, kind) ? registry[kind] : undefined;
      if (typeof card === 'function') {
        try {
          const mapped = card(event);
          if (typeof mapped?.type !== 'string') throw new Error();
          return event.parentCallId ? { ...mapped, parentCallId: event.parentCallId } : mapped;
        }
        catch { return { type: 'notice', level: 'warning', parentCallId: event.parentCallId, text: 'Unable to render native event: ' + kind }; }
      }
      if (card) return { ...event, type: 'native.message', nativeKind: kind, label: card.label, phase: card.phase ?? event.phase };
      if (event.type === 'user.message' && event.source === 'injected')
        return { ...event, type: 'native.message', nativeKind: 'injected', label: event.label || 'Injected' };
      if (event.type === 'notice' && event.level === 'warning' && startupDiagnostic?.(event))
        return { ...event, diagnostic: true };
      return event;
    });
  }
  async history(id, sessionId, events, native) {
    const { history } = this.policy(id);
    return history ? history(events, sessionId, native) : { events };
  }
  delivery(id, capabilities) {
    const policy = this.policy(id);
    const direct = capabilities.steer ?? policy.steer;
    return { direct, images: capabilities.steerImages ?? direct };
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
    return !this.backends.has(id) && id.startsWith('plugin:');
  }
  policy(id) {
    return this.#policies.get(id) ?? adapterPolicy(id);
  }
  register(adapter, policy = adapter.policy) {
    if (this.backends.has(adapter.id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
    if (adapter.focus) adapter.onExtensionChange = this.changed;
    const base = adapterPolicy(adapter.id);
    this.#policies.set(adapter.id, adapter.bundled && base.peerPolicy
      ? { ...base.peerPolicy, ...policy, kind: 'native', channelBinding: base.channelBinding }
      : adapterPolicy(adapter.id, policy));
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
    const protocols = new Map();
    for (const [rows, prepare] of [[specs, preset], [custom, user]]) {
      for (const spec of rows) {
        const adapter = module.createAcpBackend(prepare(spec), spec.key);
        entries.push(adapter);
        protocols.set(adapter, { kind: 'acp', ...adapter.policy });
      }
    }
    const ids = new Set(this.backends.keys());
    for (const { id } of entries) {
      if (ids.has(id)) throw new AgentError('duplicate-backend', 'Duplicate agent id');
      ids.add(id);
    }
    for (const adapter of entries) this.register(adapter, protocols.get(adapter));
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
    try {
      await Promise.all(this.all().map(adapter => adapter.dispose?.()));
      for (const policy of this.#policies.values()) await policy.disposeModule?.(this.module);
    } finally { await this.extensions.close(); }
  }
}
