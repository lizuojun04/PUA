import { bundledPlugins, customChannel } from './harness-plugins.js';

const routes = new Map();
for (const { id, channel, policy } of bundledPlugins.values()) {
  if (!channel) continue;
  routes.set(id, channel);
  if (policy?.peer) routes.set(policy.peer, channel);
}

export const CHANNEL_TARGETS = [...routes.keys()];
export const credentialTargets = CHANNEL_TARGETS.filter(id => routes.get(id).storage !== 'binding');
export const channelAdapter = id => routes.get(id) ?? (customChannel(id) ? { storage: 'binding' } : undefined);
export const nativeProtocolOf = id => channelAdapter(id)?.protocol ?? 'multi';
