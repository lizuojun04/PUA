import { managementPanel } from './management.js';
import { nativePlugins } from './plugins.js';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { join } from 'node:path';
import { expandTilde, readJsonQuiet, resolveHome, isRecord } from '../../oauth-files.js';
import { AgentError } from '../../errors.js';
import { controls, workPanel, imageCommands } from './session.js';
import { permissionControls } from './permissions.js';
import { openCodeListener, openCodeEndpointOptions } from './native.js';
import { panels } from './service.js';

const run = promisify(execFile);

export const policy = {
  sessionDeletion(file, args) {
    if (args.some(arg => /^--(port|hostname|mdns)(=|$)/.test(arg))) return;
    return {
      offlineOnly: true,
      accepts: id => /^ses_[A-Za-z0-9]+$/.test(id),
      async remove(id, env) {
        const { stdout, stderr } = await run(file, ['session', 'delete', id], { env, timeout: 30000 })
          .catch(() => { throw new AgentError('delete-failed', 'OpenCode could not delete this session. Check opencode session delete on this host.'); });
        if (!(stdout + stderr).includes('Session ' + id + ' deleted'))
          throw new AgentError('delete-unconfirmed', 'OpenCode did not confirm deletion. Refresh the session list.');
      },
    };
  },
  fullAccess: { id: 'full-access' },
  defaultModes: ['build', 'plan'],
  nativePlugins,
  panels: (native, context) => [...panels(native), ...(native.inspect ?
    [workPanel(native.inspect), managementPanel(native.management,context)] : [])],
  acpExtension: openCodeAcp,
  mcpTables: (data, project) => [{ project, table: data.mcp }],
  mcpSources({ add, home, env, channel, projects }) {
    const configs = (folder, project) => {
      for (const name of ['opencode.json', 'opencode.jsonc']) add(join(folder, name), project, 'jsonc');
    };
    configs(join(env.XDG_CONFIG_HOME || join(home, '.config'), 'opencode'));
    if (env.OPENCODE_CONFIG) add(env.OPENCODE_CONFIG, null, 'jsonc');
    if (env.OPENCODE_CONFIG_DIR) configs(env.OPENCODE_CONFIG_DIR);
    configs(channel);
    configs(join(channel, 'config/opencode'));
    for (const folder of projects) {
      configs(folder, folder);
      configs(join(folder, '.opencode'), folder);
    }
  },
  loginCommand: ['opencode', 'OpenCode'],
  async account({ backend, action, provider, env, signOut }) {
    const accounts = () => openCodeAccounts(env);
    if (action === 'logout') {
      if (typeof provider !== 'string' || provider.startsWith('-') || !accounts().includes(provider))
        throw new AgentError('bad-request', 'Choose an existing OAuth account.');
      await signOut(['auth', 'logout', provider]);
      if (accounts().includes(provider)) throw new AgentError('auth-command-failed', 'The selected account is still signed in.');
    } else if (action !== 'status') throw new AgentError('unsupported', 'Use opencode auth login on this host.');
    const providers = accounts().map(id => ({ id, name: id, via: 'oauth', state: 'ready' }));
    return { backend, method: 'providers', login: false, providers, auth: providers.length ? 'ok' : 'missing' };
  },
  detectOAuth: detectOpenCode,
  pool: {
    excludes: ['PUA_OPENCODE_API_KEY', 'OPENCODE_CONFIG', 'OPENCODE_CONFIG_CONTENT', 'OPENCODE_AUTH_CONTENT'],
    listener: openCodeListener,
  },
  modelId: (label, channel) => 'pua-' + channel.id + '/' + label,
};

function openCodeAccounts(env = process.env, home = resolveHome(env)) {
  const base = expandTilde(env.XDG_DATA_HOME?.trim(), home) || join(home, '.local', 'share');
  const auth = readJsonQuiet(join(base, 'opencode', 'auth.json'));
  return Object.entries(auth ?? {}).filter(([, entry]) => isRecord(entry) &&
    (entry.type === 'oauth' || entry.refresh || entry.access)).map(([id]) => id).sort();
}

function detectOpenCode(env, home) {
  const providers = openCodeAccounts(env, home);
  return providers.length ? { status: 'ok', detail: providers.join(',') } : { status: 'missing' };
}

function openCodeAcp() {
  const images = imageCommands();
  return {
    async prepareSession(launch) {
      if (!launch.args.includes('acp') || launch.args.some(a => /^--(port|hostname|mdns)(=|$)/.test(a))) return;
      const endpoint = await openCodeEndpointOptions();
      return {launch:endpoint.launch(launch),service:endpoint.service};
    },
    capabilities(context) {
      const { service, sessionId, emit, init, whileIdle } = context;
      if (init && init.agentInfo?.name !== 'OpenCode') return {};
      const permissions = init && context.agentModes && permissionControls(context);
      if (service) this.dispose = service.watch(sessionId, emit);
      return { ...(service && controls(service, sessionId, emit, whileIdle)), ...permissions,
        submitPrompt: blocks => images.submit(context, blocks) };
    },
    update({ params }) {
      images.observe(params?.update);
      const child = params?.update?._meta?.['opencode/child-session'] ?? params?._meta?.['opencode/child-session'];
      if (!child) return;
      const childId = typeof child === 'string' ? child : child.sessionId ?? child.id;
      if (!childId) return { consume: true, events: [{ type: 'notice', level: 'warning', text: 'Missing child session ID' }] };
      return { childId, title: child.title, description: child.description };
    },
  };
}
