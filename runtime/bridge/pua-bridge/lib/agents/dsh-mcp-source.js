import { fingerprint, supported } from './mcp-access.js';

const namePattern = /^[A-Za-z0-9_-]{1,32}$/;

export function mcpEntries(ctx) {
  const entries = new Map();
  const add = (name, source, config, dsh) => {
    if (!namePattern.test(name) || ['peers', 'ask_dsh'].includes(name)) return;
    if (entries.has(name)) {
      entries.get(name).available = false;
      return;
    }
    const { enabled, ...settings } = config;
    entries.set(name, { name, source, nativeAccess: { id: 'dsh', label: 'DSH', enabled: dsh }, excludedAgents: ['dsh'], settings, available: supported(settings),
      revision: fingerprint([source, settings]) });
  };
  const hosted = ctx.get('mcpManager')?.config.servers.get() ?? {};
  for (const [name, config] of Object.entries(hosted)) add(name, 'host', config, config.enabled !== false);
  for (const { entry } of ctx.get('configEditor')?.configuration() ?? []) {
    const { name, id, config } = entry.options;
    if (name === '@deepseek-ai/dsh-mcp-manager/server' && typeof config?.serverName === 'string') {
      add(config.serverName, id, config, !entry.disabled);
    }
  }
  return entries;
}
