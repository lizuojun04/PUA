import { action, done, input, panel, resourcePanel, select, text } from '../../session-panels.js';
import { userMcpName } from '../../mcp-names.js';

function resources(query) {
  const title = 'MCP app resources';
  return panel('resources', title, async () => {
    const entries = new Map();
    for (const server of await query().mcpServerStatus()) {
      if (server.status !== 'connected') continue;
      for (const tool of server.tools ?? []) {
        const uri = tool._meta?.ui?.resourceUri ?? tool._meta?.['ui/resourceUri'];
        if (typeof uri === 'string' && uri.startsWith('ui://'))
          entries.set(server.name + ' · ' + uri, { server: server.name, uri });
      }
    }
    if (!entries.size) return { title, components: [text('Resources', 'No connected tool advertised a UI resource.')] };
    return { title, state: entries, components: [select('item', 'Resource', [...entries.keys()])],
      actions: [action('read','View source')] };
  }, ({ state, values }) => resourcePanel((server, uri) => query().readMcpResource(server, uri))
    .panel.action({ values: state.get(values.item) }));
}

const dynamic = new WeakMap();
const managed = new WeakMap();

async function replace(api, manual, host) {
  const result = await api.setMcpServers({ ...manual, ...host });
  const saved = data => Object.fromEntries(Object.entries(data).filter(([key]) => !Object.hasOwn(result.errors, key)));
  dynamic.set(api, saved(manual));
  managed.set(api, saved(host));
  return result;
}

export async function refreshMcp(native, specs, previous, rows) {
  const api = native?.query?.();
  if (!api?.setMcpServers || !api.mcpServerStatus) return false;
  const manual = dynamic.get(api) ?? {}, prior = managed.get(api) ?? {};
  const fixed = name => previous.has(name) && !Object.hasOwn(prior, name);
  for (const [name, revision] of previous) {
    if (fixed(name) && !rows.some(row => row.name === name && row.revision === revision)) return false;
  }
  const active = await api.mcpServerStatus();
  if (active.some(s => s.config?.type === 'sdk')) return false;
  const host = Object.create(null);
  for (const { name, command, args } of specs) {
    if (fixed(name)) continue;
    if (Object.hasOwn(manual, name) || (!Object.hasOwn(prior, name) && active.some(s => s.name === name))) return false;
    host[name] = { type: 'stdio', command, args };
  }
  const { errors } = await replace(api, manual, host);
  return !Object.keys(errors).length;
}

function servers(query, { idle, refresh }) {
  const title = 'Session MCP servers';
  const open = async () => {
    const api = query();
    const active = await api.mcpServerStatus();
    const saved = Object.keys(dynamic.get(api) ?? {});
    const components = [text('Scope', 'Replace the current session’s dynamic server set. Existing host and plugin entries cannot be redefined here.')];
    const actions = [];
    if (api.setMcpServers) {
      components.push(text('Current dynamic servers', saved.join(', ') || 'None'));
      actions.push(action('edit','Replace dynamic servers'));
    }
    if (api.setMcpPermissionModeOverride && active.length) {
      components.push(select('server', 'Server', active.map(s => s.name)));
      actions.push(action('permissions','Permission override'));
    }
    return { title, components, actions, state: { api } };
  };
  return panel('session-mcp', title, open, async ({ state, values, action: id }) => {
    const api = query();
    if (api !== state.api) return done('Session restarted. Reopen this panel.');
    if (id === 'permissions') return { title: values.server, state: { api, name: values.server },
      components: [select('mode','Permission mode',['default','auto','inherit'])],
      actions: [action('apply','Apply override','Change the permission override for this server?')] };
    if (id === 'edit') return { title, state, components: [
      text('Configuration', 'JSON object keyed by server name. Use {} to disconnect prior dynamic servers. Do not paste secrets.'),
      input('servers', 'Session servers (stdio, sse or http)'),
    ], actions: [action('replace', 'Replace', 'This can run commands on the session host and disconnect previous dynamic servers. Apply?')] };
    if (!idle()) return done('Wait for an idle session.');
    if (id === 'apply') {
      const { warning } = await api.setMcpPermissionModeOverride(state.name, values.mode === 'inherit' ? null : values.mode);
      return done(warning || 'Permission override updated.');
    }
    let data;
    try { data = JSON.parse(values.servers); } catch { return done('Invalid server JSON.'); }
    if (!data || typeof data !== 'object' || Array.isArray(data)) return done('Expected an object keyed by server name.');
    const saved = dynamic.get(api) ?? {}, host = managed.get(api) ?? {};
    const active = await api.mcpServerStatus();
    if (active.some(s => s.config?.type === 'sdk')) return done('In-process SDK servers would be disconnected. No change made.');
    for (const [name, config] of Object.entries(data)) {
      if (!userMcpName(name) || Object.hasOwn(host, name) || (!Object.hasOwn(saved, name) && active.some(s => s.name === name)))
        return done('Invalid, reserved or already connected server name.');
      if (!config || !['stdio','http','sse'].includes(config.type ?? 'stdio') ||
          !(config.type === 'http' || config.type === 'sse' ? config.url : config.command))
        return done('Each server needs a stdio command or HTTP/SSE URL.');
    }
    const { added, removed, errors } = await replace(api, data, host);
    await refresh();
    return { title, components: [text('Added', added.join(', ') || 'None'), text('Removed', removed.join(', ') || 'None'),
      text('Failed', Object.keys(errors).join(', ') || 'None')] };
  });
}

export function settings(query, ctx) {
  const api = query();
  const commands = [];
  if (api.mcpServerStatus && api.readMcpResource) commands.push(resources(query));
  if (api.mcpServerStatus && (api.setMcpServers || api.setMcpPermissionModeOverride)) commands.push(servers(query, ctx));
  if (api.setMaxThinkingTokens) commands.push(panel('thinking-budget', 'Session thinking settings', () => ({
    title: 'Session thinking settings', components: [
      text('Budget', 'Blank restores the default. Zero disables thinking. Adaptive models may treat a positive value as on.'),
      { ...input('tokens','Maximum thinking tokens'), required: false },
      select('display', 'Display', ['unchanged','default','summarized','omitted','highlights']),
    ], actions: [action('apply','Apply to this session')],
  }), async ({ values }) => {
    const raw = values.tokens.trim();
    if (raw && (!/^\d+$/.test(raw) || !Number.isSafeInteger(Number(raw)))) return done('Enter a non-negative integer.');
    if (!ctx.idle()) return done('Wait for an idle session.');
    const args = [raw ? Number(raw) : null];
    if (values.display !== 'unchanged') args.push(values.display === 'default' ? null : values.display);
    try { await query().setMaxThinkingTokens(...args); }
    catch { return done('SDK rejected the update. Check the budget separately, since display settings can fail after the budget changes.'); }
    return done('Thinking settings accepted by the SDK.');
  }));
  if (api.updateSettings) commands.push(panel('settings', 'Native settings', () => ({
    title: 'Native settings', components: [input('value', 'Setting value')],
    actions: [action('style','Set project output style','Write outputStyle to local project settings?'),
      action('effort','Save model effort','Save effortLevel to user settings for this model? The active level stays unchanged.')],
  }), async ({ values, action: id }) => {
    if (!ctx.idle()) return done('Wait for an idle session.');
    if (id === 'style') await query().updateSettings('localSettings', { outputStyle: values.value });
    else await query().updateSettings('userSettings', { effortLevel: values.value });
    await ctx.refresh();
    return done('Native settings saved.');
  }));
  return commands;
}
