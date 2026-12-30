import { modeDefaults } from './session-modes.js';
import { channelAdapter } from './channel-adapters.js';
import { bundledPlugins, loadEntry } from './harness-plugins.js';

const policies = new Map();
const extensions = [];
for (const plugin of bundledPlugins.values()) {
  let hooks;
  try { hooks = plugin.entry ? await loadEntry(plugin.dir, plugin.entry) : {}; }
  catch {
    process.emitWarning(plugin.dir + ': adapter unavailable');
    bundledPlugins.delete(plugin.id);
    continue;
  }
  extensions.push(hooks);
  const policy = { kind: plugin.acp ? 'acp' : 'native', ...plugin.policy, ...hooks.policy };
  if (hooks.peerPolicy) policy.peerPolicy = hooks.peerPolicy;
  if (policy.pool) {
    policy.launch = ({ id, shared, root, routed }) => ({
      sharedAcp: (launch, Connection) => routed() ? undefined : shared.prepare(id, launch, Connection, root),
    });
  }
  policies.set(plugin.id, policy);
}

export const loginOptions = root => Object.assign({}, ...extensions.map(hooks => hooks.loginOptions?.(root)));

export function multiProviderRoute(...args) {
  for (const hooks of extensions) {
    const route = hooks.multiProviderRoute?.(...args);
    if (route) return route;
  }
  return null;
}

export function adapterPolicy(id, policy) {
  const defaults = policies.get(id);
  const custom = id.startsWith('custom-');
  const kind = policy?.kind ?? defaults?.kind ?? (custom ? 'acp' : 'native');
  return { channelBinding: !!channelAdapter(id), queueInHub: kind === 'acp', steer: false,
    custom, ...defaults, ...policy, kind };
}

export function describeHarness(policy, { installable, custom, bundled }) {
  return {
    hostLogin: !!policy.managedLogin, logout: policy.logout, logoutNotice: policy.logoutNotice,
    loginHint: policy.loginHint, channelBinding: policy.channelBinding,
    installable, sessionSource: policy.sessionChannel, bundled: Boolean(bundled || policy.bundled),
    steer: policy.steer, supportsApiKey: !!policy.apiKeyForm, apiKeyForm: policy.apiKeyForm,
    signOutBeforeLogin: policy.signOutBeforeLogin, loginCode: policy.loginCode,
    supportsPreviewBeforeWake: policy.previewBeforeWake, supportsUsage: !!policy.usage,
    channelEffortLevels: policy.channelEffortLevels, ...modeDefaults(policy),
    modeCommand: policy.modeCommand, multiple: policy.multiple, component: policy.component, installNotice: policy.installNotice,
    featured: policy.featured, executableOverride: !custom && !policy.multiple && !bundled && !policy.bundled,
  };
}

export function channelOptions(policy, channel) {
  const options = new Map();
  for (const raw of [channel.modelSlots?.default, ...channel.models].filter(Boolean)) {
    const label = policy.modelLabel?.(raw) ?? raw.replace(/\[1m\]$/i, '');
    const id = policy.modelId?.(label, channel) ?? label;
    options.set(id, { id, label });
  }
  return [...options.values()];
}
