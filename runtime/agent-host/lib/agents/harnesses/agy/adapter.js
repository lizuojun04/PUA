import { sessionInfo, metadata } from './session.js';
import { join } from 'node:path';
import { inspectAgy, sessionDeletion } from './native.js';
import { agyHistory } from '../../agy-history.js';
import { agyUsage, invalidateAgyUsage } from '../../agy-usage.js';
import { apiKeyEnv } from '../../api-keys.js';
import { resolveAcpChannelEnv } from '../../acp-env.js';

export const policy = {
  defaultModes: ['default', 'accept-edits', 'plan'],
  fullAccess: {
    process: true, description: 'Skip tool approvals. Sandbox settings still apply.',
    launch(args, full) {
      const rest = args.filter(arg => !/^--dangerously-skip-permissions(?:=.*)?$/.test(arg));
      return full ? [...rest, '--dangerously-skip-permissions'] : rest;
    },
    active: args => args.some(arg => /^--dangerously-skip-permissions(?:=true)?$/.test(arg)),
  },
  sessionDeletion,
  panels: sessionInfo,
  commands: session => {
    const review = session.capabilities.native?.artifacts;
    return review ? [{ name: 'artifact', description: 'Review session artifacts', review }] : [];
  },
  acpExtension: module => ({
    ...metadata(),
    authentication: module.agyAuthentication,
    todo: { name: 'update_steps', read: module.agyTodoItems },
  }),
  nativePlugins: { prefix: ['plugin'], verbs: {
    list: ['list'], install: ['install', '{target}'], uninstall: ['uninstall', '{target}'],
    enable: ['enable', '{target}'], disable: ['disable', '{target}'], validate: ['validate', '{target}'],
    import: ['import', '{target}'],
  } },
  renameInCli: id => ({ executable: 'agy', args: ['--conversation', id], command: '/rename' }),
  mcpUrlField: 'serverUrl',
  mcpSources({ add, home, workspaces }) {
    for (const folder of ['config', 'antigravity', 'antigravity-cli'])
      add(join(home, '.gemini', folder, 'mcp_config.json'));
    for (const cwd of workspaces) add(join(cwd, '.agents/mcp_config.json'), cwd);
  },
  detectOAuth(_env, _home, _dataDir, cachedStatus) {
    return cachedStatus === 'ok' || cachedStatus === 'missing'
      ? { status: cachedStatus, detail: 'cli-status' } : { status: 'unknown' };
  },
  pool: { excludes: ['GEMINI_API_KEY', 'GOOGLE_GEMINI_BASE_URL'] },
  presetEnv(base, { module, dataDir, debug, channels, gateway, root, backendId }) {
    const keys = apiKeyEnv(module, backendId, dataDir(), debug);
    if (!Object.hasOwn(keys, 'GEMINI_API_KEY')) return base;
    const resolved = channels().resolveForBackend(backendId);
    if (!resolved) return { ...base, ...keys };
    const channel = resolved.channel;
    const gatewayEndpoint = channel.transport === 'gateway' ? gateway() : undefined;
    if (channel.transport === 'gateway' && !gatewayEndpoint) return base;
    return { ...base, ...resolveAcpChannelEnv({ dataRoot: root, backendId, channel, key: keys.GEMINI_API_KEY, gatewayEndpoint }) };
  },
  modeCommand: 'mode', apiKeyForm: 'key', featured: true,
  environment: env => ({ ...env, AGY_ENABLE_SHARED_SERVER: '0' }),
  inspect: ({ login, row, env, locate, phone, kind }) =>
    !phone && (login || kind === 'reload' || kind === 'update') ? inspectAgy(row?.executablePath ?? locate(), env) : undefined,
  history: async (events, id) => ({ events: await agyHistory(events, id) }),
  usage: agyUsage, invalidateUsage: invalidateAgyUsage,
};
