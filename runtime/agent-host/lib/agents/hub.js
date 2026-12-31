import { acpDelegates } from './acp-delegates.js';
import { acpDetails } from './acp-details.js';
import { acpUpdates } from './acp-updates.js';
import { acpForms } from './acp-forms.js';
import { HistoryPages } from './history-pages.js';
import { pluginManager } from './native-plugins.js';
import { MAX_LOG, logOf, notesOf, retain, recovery } from './session-history.js';
import { SessionTitle } from './session-title.js';
import { CommandRegistry } from './command-registry.js';
import { credentialsDir } from './pua-home.js';
import { describeHarness, channelOptions } from './harness-policy.js';
import { HostNetwork } from './network.js';
import { applyMode, currentMode, full, modeEvent, modeId, sessionModes } from './session-modes.js';
import { trackMaintenance, reloadSession, replaceSessions, requireResting, resting as sessionResting } from './harness-maintenance.js';
import { McpApprovals, refreshNativeMcp, reloadChoices } from './session-mcp.js';
import { HarnessUpdates, versionTarget } from './harness-updates.js';
import { GatewaySessions } from './gateway-sessions.js';
import { SessionCatalogs } from './session-catalogs.js';
import { probeHealth } from './probe-health.js';
import { replyBoundary } from './fork.js';
import { SessionLibrary, titleEvent } from './session-library.js';
import { createHash, randomUUID } from 'node:crypto';
import { readFileSync, writeFileSync, accessSync, constants, existsSync, mkdirSync, statSync } from 'node:fs';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { isAbsolute, join } from 'node:path';
import { HarnessRegistry, phoneRuntime, bundledHarnesses, loginOptions, multiProviderRoute } from './harness-registry.js';
import { CliEnvironmentManager, fallbackLocateExecutable, normalizeEnv, pathKeyOf, splitPathEnv } from './cli-env.js';
import { launchOptions, normalizeArgs } from './launch-args.js';
import { SandboxLinks } from './sandbox-links.js';
import { CliPaths } from './cli-paths.js';
import { uninstallPlan } from './agent-uninstall.js';
import { installationOf, installAgent } from './agent-install.js';
import { CustomAcpAgents, customAgentRow } from './custom-acp.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { activeApiKey, API_KEY_BACKENDS, listApiKeys, removeApiKey, saveApiKey, useApiKey } from './api-keys.js';
import { attachCustomAcpEnv, channelHomeSlug, cleanChannelHome, resolveAcpChannelEnv } from './acp-env.js';
import { detectOAuth } from './oauth-detect.js';
import { nativeProtocolOf, channelAdapter } from './channel-adapters.js';
import { Asks, permissionOf } from './asks.js';
import { AgentError } from './errors.js';
import { createHandoff } from './handoff.js';
import { decodeImages, imageLimits, StagedImages } from './image-input.js';
import { AgentLogin } from './login.js';
import { Presence } from './presence.js';
import { PeerServer } from './peer-server.js';
import { activeChannelSummary, listChannelModels, ModelChannels, targetIdsOf } from './channels.js';
import { SessionCost } from './session-cost.js';
import { SessionActivity } from './session-activity.js';
import { HostState } from './host-state.js';
import { SessionSettings } from './session-settings.js';
import { FileUploads } from './file-upload.js';
import { readInstructionFile, writeInstructionFile } from './instruction-files.js';
import { newId } from '../hive/feed.js';
import { Node } from '../hive/node.js';

export { AgentError };


const NO_JOURNAL = { push() {}, flat: () => [] };
const RELAYED_FEED = /^hive$/;
const DETECT_TTL_MS = 30_000;
const DETECT_TIMEOUT_MS = 20_000;
const PHONE_ACP_DETECT_TIMEOUT_MS = 45_000;
const ENV_REFRESH_DEBOUNCE_MS = 2_000;
const TIMED_OUT = Symbol('timed-out');
const CLOSED_LOGS = 16;
function sessionActions(backend, caps) {
  const catalog = backend?.catalog;
  const available = catalog?.actions?.() ?? {};
  return [
    ...(caps?.rename || catalog?.rename || available.rename ? ['rename'] : []),
    ...(caps?.fork || caps?.forkSession || available.fork ? ['fork'] : []),
    ...(caps?.archiveSession || catalog?.archive || available.archive ? ['archived'] : []),
    ...(caps?.deleteSession || catalog?.delete ? ['delete'] : []),
  ];
}

const MAX_IMAGES = 200;
const MAX_QUEUED = 20;
const CONTEXT_MOVES = new Set(['turn.end', 'compaction.end', 'model.changed']);
const textOf = event => (event.blocks ?? []).filter(block => block.type === 'text').map(block => block.text).join('');
const FOLLOW_GRACE_MS = 15_000;
const IMAGE_EVENTS = new Set(['user.message', 'assistant.message', 'tool.result']);
const FLAGS = ['inventory', 'permissions', 'questions', 'compact', 'init', 'context', 'tasks', 'account', 'fork', 'rewind', 'goals', 'subagents', 'rename'];
const METHODS = { subagentHistory: ['subagents', 'history'], mcpReconnect: ['mcp', 'reconnect'], mcpToggle: ['mcp', 'toggle'] };

const withTimeout = (promise, ms, fallback) => {
  let timer;
  return Promise.race([promise, new Promise(resolve => { timer = setTimeout(() => resolve(fallback), ms); })])
    .finally(() => clearTimeout(timer));
};

const optional = (name, value) => (value === undefined ? {} : { [name]: value });
const levelOf = level => ({ id: level.id, label: level.label, ...optional('description', level.description) });
const imageOf = ref => ({ id: ref.id, width: ref.width, height: ref.height, ...optional('mediaType', ref.mediaType), ...optional('name', ref.name) });

function commandExistsOnPath(command, env = process.env) {
  const candidates = [];
  if (isAbsolute(command) || command.includes('/') || command.includes('\\')) {
    candidates.push(command);
  } else {
    for (const dir of splitPathEnv(env[pathKeyOf(env)] ?? '')) {
      candidates.push(join(dir, command));
    }
  }
  for (const file of candidates) {
    try {
      if (!statSync(file).isFile()) continue;
      accessSync(file, constants.X_OK);
      return true;
    } catch {  }
  }
  return false;
}

export class AgentHub {
  #library;
  #dataRoot;
  #logger;
  #appVersion;
  #maxLive;
  #idleMs;
  #phone;
  #module;
  #vendor;
  #tokens;
  #custom;
  #settings;
  #settingsSynced = false;
  #cliPaths;
  #launchArgs;
  #cliEnv;
  #network;
  #applyingNetwork = false;
  #detected = new Map();
  #detecting = new Set();
  #detectPending = new Map();
  #detectSeq = new Map();
  #querying = new Set();
  #catalogs = new Map();
  #pluginLists = new Map();
  catalogs = new SessionCatalogs((backend, cwd, onCached) =>
    this.sessions(backend, { cwd, cached: true, onCached }));
  #listeners = new Set();

  onChange(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  #invalidateCatalog(backend) {
    this.#catalogs.delete(backend);
    this.catalogs.invalidate(backend);
  }

  #changed(backend, catalog = false, config = true) {
    this.state.changed(config);
    if (catalog) this.catalogs.changed(backend);
    this.hive?.look();
    for (const listener of this.#listeners) listener({ backend, catalog });
  }

  #live = new Map();
  #closedLogs = new Map();
  #operations = new Map();
  #reservations = new Set();
  #closing = new Set();
  #uncleaned = new Set();
  #uncleanedUploads = new Set();
  #installing = new Map();
  #updates = new HarnessUpdates();
  #maintenanceRevision = 0;
  #installTimeoutMs;
  #stopInstall = new AbortController();
  #login = new AgentLogin({
    onComplete: id => {
      if (this.#registry.policy(id).cacheLogin) this.#cachedLogin.delete(id);
      this.#invalidateDetection(id);
      this.#invalidateCatalog(id);
      this.#changed(id, true);
    },
    ...loginOptions(() => this.#dataRoot),
    resolveOverride: id => this.#cliPaths.getSync(id),
    resolveEnv: () => {
      const rawPath = process.env[pathKeyOf(process.env)] ?? '';
      const delta = rawPath === '' ? {} : this.#cliEnv.cachedDelta();
      return Object.keys(delta).length > 0 ? normalizeEnv(process.env, delta) : process.env;
    },
    locateExecutable: () => (typeof this.#vendor?.locateExecutable === 'function' ? this.#vendor.locateExecutable : undefined),
  });
  #reaper;
  #usageTimer;
  #load;
  #gatewaySessions = new GatewaySessions();
  #gatewayFactory;
  #gatewayModule;
  #gateway;
  #pinnedGatewayRoutes = new Map();
  #specs = new Map();
  #baseCommands = new Map();
  #cachedLogin = new Map();
  #mcpServers;
  mcpAccess;
  #mcpKeys = new Map();
  #channels;
  #channelOps = Promise.resolve();
  #disposed = false;
  #peerServer;
  #registry;
  #peerDrivers;
  #node(root) {
    const file = join(root, 'host-id');
    mkdirSync(root, { recursive: true, mode: 0o700 });
    let id;
    try { id = readFileSync(file, 'utf8'); }
    catch (error) {
      if (error.code !== 'ENOENT') throw error;
      id = newId();
      try { writeFileSync(file, id, { flag: 'wx', mode: 0o600 }); }
      catch (e) {
        if (e.code !== 'EEXIST') throw e;
        id = readFileSync(file, 'utf8');
      }
    }
    return new Node(id, {
      journal: NO_JOURNAL,
      may: (_peer, feed) => {
        const i = feed.indexOf('/');
        return i > 0 && (feed.slice(0, i) === id || RELAYED_FEED.test(feed.slice(i + 1)));
      },
    });
  }

  constructor({ dataRoot, logger, appVersion, maxLive, idleMs, installTimeoutMs, load, gatewayFactory, mcpServers, mcpAccess, adapters = [], onExtensionChange, peers, cliEnv } = {}) {
    this.#phone = phoneRuntime();
    this.#dataRoot = dataRoot;
    this.node = this.#node(dataRoot);
    this.#library = new SessionLibrary(dataRoot);
    this.state = new HostState(dataRoot, () => ({
      network: this.#network?.status, live: this.liveSessions(), devices: this.hive?.devices, library: this.#library.metadata(), hostId: this.node.id, boot: this.node.boot, maintenanceRevision: this.#maintenanceRevision,
      jobs: [...this.#installing].map(([backend, job]) => ({ backend, kind: job.kind,
        stage: job.progress?.stage, percent: job.progress?.percent })),
    }), () => this.#library.ready());
    this.#custom = new CustomAcpAgents(dataRoot);
    this.#cliPaths = new CliPaths(dataRoot);
    this.#launchArgs = new CliPaths(dataRoot, 'launch-args.json', normalizeArgs);
    this.#cliEnv = cliEnv ?? new CliEnvironmentManager();
    this.#logger = logger;
    this.#appVersion = appVersion;
    this.#installTimeoutMs = installTimeoutMs;
    this.#maxLive = maxLive ?? (this.#phone ? 2 : 4);
    this.#idleMs = idleMs ?? (this.#phone ? 10 : 30) * 60_000;
    this.#settings = new SessionSettings(dataRoot, { idleMinutes: this.#idleMs / 60_000, maxLive: this.#maxLive });
    this.#load = load ?? bundledHarnesses;
    this.#gatewayFactory = gatewayFactory ?? (() => import('./gateway.js'));
    this.#mcpServers = mcpServers;
    this.mcpAccess = mcpAccess;
    this.#registry = new HarnessRegistry(adapters, onExtensionChange);
    if (mcpAccess?.manager) {
      mcpAccess.agentIds = () => [...this.#registry.backends.keys()];
      mcpAccess.changed = async () => {
        const { servers } = await mcpAccess.list();
        for (const live of this.#live.values()) {
          live.nextMcp = servers;
          this.#refreshNativeMcp(live);
        }
        this.state.changed(true);
      };
    }
    this.#peerDrivers = peers;
    if (peers) {
      if (mcpAccess) this.#peerServer = new PeerServer(dataRoot);
      this.hive = new Presence(this.node, () => this.#presence(peers), logger);
      this.hive.subscribe(() => this.state.changed());
      this.state.name.on('change', () => this.hive.look());
    }
    this.#reaper = setInterval(() => this.#reap(), 60_000);
    this.#reaper.unref?.();
    this.#usageTimer = setInterval(() => {
      for (const live of this.#live.values()) {
        if (live.clients.size || live.feed.readers.size) this.#refreshUsage(live);
      }
    }, 30_000);
    this.#usageTimer.unref?.();
  }

  #getChannels(module) {
    return this.#channels ??= new ModelChannels({
      module,
      file: join(this.#dataRoot, 'model-channels.json'),
      dataRoot: this.#dataRoot,
      dirOf: id => this.#dataDir(id),
      debug: this.#debug,
      login: this.#login,
    });
  }

  #resolveAcpEnv(module, backendId) {
    if (typeof module.fileChannelTokens !== 'function') return {};
    const resolved = this.#getChannels(module).resolveForBackend(backendId);
    if (!resolved) return {};
    const isGateway = resolved.channel.transport === 'gateway';
    const gw = isGateway ? this.#gatewaySessions.endpoint(backendId, this.#gateway?.endpointFor(backendId)) : undefined;
    if (isGateway && !gw) return {};
    return resolveAcpChannelEnv({
      dataRoot: this.#dataRoot,
      backendId,
      channel: resolved.channel,
      key: resolved.token,
      gatewayEndpoint: gw,
    });
  }

  #applyCommandOverride(spec, backendId, fresh = false) {
    const baseCommand = spec.command;
    this.#baseCommands.set(backendId, baseCommand);
    const target = fresh ? spec : { ...spec };
    Object.defineProperty(target, 'command', {
      enumerable: true,
      configurable: true,
      get: () => this.#cliPaths.getSync(backendId) ?? baseCommand,
    });
    return target;
  }

  #privateEnv(backendId, env) {
    env = this.#registry.policy(backendId).environment?.(env) ?? env;
    if (!this.mcpAccess?.managed) return env;
    const tmp = join(this.#dataRoot, 'tmp', channelHomeSlug(backendId));
    mkdirSync(tmp, { recursive: true, mode: 0o700 });
    const result = { ...env, TMPDIR: tmp, TMP: tmp, TEMP: tmp };
    for (const name of new Set([...Object.keys(process.env), ...Object.keys(env)])) {
      if (/(?:^|_)(?:API_KEY|AUTH_TOKEN|ACCESS_TOKEN|REFRESH_TOKEN|CLIENT_SECRET|CUSTOM_HEADERS)$/.test(name) ||
          /^(?:OPENAI|ANTHROPIC|GEMINI|DEEPSEEK|CODEX|GOOGLE|CLAUDE)_.*(?:TOKEN|KEY|BASE_URL)$/.test(name)) {
        result[name] = undefined;
      }
    }
    return result;
  }

  #cliEnvDelta(backendId) {
    return this.#privateEnv(backendId, this.#cliEnv.cachedDelta());
  }

  #wrapPresetSpec(module, spec) {
    const backendId = spec.key;
    const wrapped = this.#applyCommandOverride(this.#registry.preset(spec, {
      module, root: this.#dataRoot, debug: this.#debug, env: () => this.#cliEnvDelta(backendId),
      channelEnv: () => this.#resolveAcpEnv(module, backendId), dataDir: () => this.#dataDir(backendId),
      channels: () => this.#getChannels(module), gateway: () => this.#gatewaySessions.endpoint(backendId, this.#gateway?.endpointFor(backendId)),
    }), backendId, true);
    this.#specs.set(backendId, wrapped);
    return wrapped;
  }

  #wrapCustomSpec(module, spec) {
    const backendId = spec.key;
    const wrapped = this.#applyCommandOverride(
      attachCustomAcpEnv(spec, () => ({ ...this.#cliEnvDelta(backendId), ...this.#resolveAcpEnv(module, backendId) })),
      backendId,
      true,
    );
    this.#specs.set(backendId, wrapped);
    return wrapped;
  }

  async focus(id) {
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    await Promise.all(this.#registry.all().map(adapter => adapter.focus?.(adapter.id === id && !this.#installing.has(id))));
  }

  async refreshMcpSources() {
    if (!this.mcpAccess?.refreshSources) return;
    const sources = this.#registry.all().filter(adapter => adapter.mcpCatalog);
    await this.mcpAccess.refreshSources(await Promise.all(sources.map(adapter => adapter.mcpCatalog())));
  }

  #refreshNativeMcp(live) {
    refreshNativeMcp(live, this.#registry.policy(live.backendId).refreshMcp,
      () => this.state.changed(true), error => this.#debug('MCP refresh: ' + cleanAgentDiagnostic(error.message)));
  }

  mcpReloads(servers) { return reloadChoices(this.#live.values(), servers); }

  async reloadMcp(key, instanceId) {
    const live = this.#require(key);
    if (instanceId !== live.instanceId) throw new AgentError('not-live', 'Select the session again.');
    if (!live.lent?.mcp) throw new AgentError('unsupported', 'This session has no Host MCP connection.');
    this.#available(live.backendId);
    await reloadSession(live, this.#recovery());
    this.state.changed(true);
  }

  extensions() {
    return Object.fromEntries(this.#registry.all().flatMap(adapter =>
      adapter.extension ? [[adapter.id, adapter.extension]] : []));
  }

  async #backends() {
    this.#module ??= this.#load().then(async module => {
      const map = await this.#registry.load(module, {
        report: (dir, reason) => this.#logger?.warn?.(`Skipping harness ${dir} (${reason})`),
        root: this.#dataRoot, peers: this.#peerDrivers, custom: await this.#custom.list(),
        preset: spec => this.#wrapPresetSpec(module, spec), user: spec => this.#wrapCustomSpec(module, spec),
      });
      this.#vendor = this.#registry.module;
      return { module: this.#vendor, backends: map };
    }).catch(error => {
      this.#module = undefined;
      throw error;
    });
    return this.#module;
  }

  #dataDir(backendId) {
    return join(this.#dataRoot, 'backends', backendId.replace(/[^A-Za-z0-9._-]/g, '-'));
  }

  #disabledFile(id) {
    return join(this.#dataRoot, 'disabled-agents', encodeURIComponent(id) + '.flag');
  }

  #checkEnabled(id) {
    if (existsSync(this.#disabledFile(id))) throw new AgentError('agent-disabled', 'Enable this agent in PUA first');
  }

  #debug = message => this.#logger?.debug?.(`agents: ${cleanAgentDiagnostic(message)}`);

  #host(backendId, cwd, locale, mcpServers, { envSnapshot, mode } = {}) {
    const logger = this.#logger;
    const hub = this;
    const overridePath = this.#cliPaths.getSync(backendId);
    const isAcp = this.#registry.policy(backendId).kind === 'acp';
    let env;
    if (!isAcp) {
      const baseEnv = this.#privateEnv(backendId, envSnapshot?.env ?? this.#cliEnv.cachedEnv());
      const overrides = {};
      const variable = this.#registry.policy(backendId).executable;
      if (overridePath && variable) overrides[variable] = overridePath;
      env = Object.keys(overrides).length > 0 ? normalizeEnv(baseEnv, overrides) : baseEnv;
    }
    return {
      cwd,
      acp: { forms: acpForms, updates: acpUpdates, details: acpDetails, delegates: acpDelegates,
        create: (target, mode) => this.start({ backendId, target, mode }), ...this.#registry.policy(backendId).acpExtension?.(this.#vendor) },
      mcpServers,
      ...(env ? { env } : {}),
      ...(envSnapshot?.loginPath !== undefined ? { loginPath: envSnapshot.loginPath } : {}),
      ...(overridePath ? { executableOverride: overridePath } : {}),
      ...launchOptions(backendId, this.#launchArgs.getSync(backendId), this.#registry.policy(backendId), mode),
      ...(!this.#phone && this.#registry.launch(backendId, {
        root: this.#dataRoot,
        routed: () => this.#channels?.resolveForBackend(backendId),
      })),
      dataDir: this.#dataDir(backendId),
      appVersion: this.#appVersion,
      locale: () => (locale === 'zh' ? 'zh' : 'en'),
      modelChannel() {
        if (!hub.#registry.policy(backendId).sessionChannel) return null;
        const route = hub.#channels?.resolveForBackend(backendId);
        if (!route) return null;
        const { channel, token } = route;
        if (channel.transport !== 'gateway') return { channel, token };
        const gatewayEndpoint = hub.#gateway?.endpointFor(backendId);
        if (!gatewayEndpoint) throw new AgentError('gateway-unavailable', 'Channel gateway is unavailable');
        return { channel, token: gatewayEndpoint.token, gatewayEndpoint };
      },
      get tokenStore() { return hub.#tokens ??= hub.#vendor.fileChannelTokens(credentialsDir(hub.#dataRoot), hub.#debug); },
      debug: this.#debug,
      warn: message => logger?.warn?.(`agents: ${cleanAgentDiagnostic(message)}`),
      stderr: line => logger?.debug?.(`agents[${backendId}]: ${cleanAgentDiagnostic(line)}`),
    };
  }

  #commandFor(backendId) {
    return this.#registry.policy(backendId).command ?? this.#baseCommands.get(backendId) ?? this.#specs.get(backendId)?.command;
  }

  #locateForBackend(backendId, module, envSnapshot) {
    const locate = typeof module?.locateExecutable === 'function' ? module.locateExecutable : fallbackLocateExecutable;
    const env = envSnapshot?.env ?? this.#cliEnv.cachedEnv();
    const overridePath = this.#cliPaths.getSync(backendId);
    const command = this.#commandFor(backendId);
    if (overridePath) {
      try {
        const found = locate(command || overridePath, { env, executableOverride: overridePath });
        if (found?.executablePath) return { ...found, source: 'override', offPath: false };
      } catch {  }
      return { missingOverride: overridePath };
    }
    const envVar = this.#registry.policy(backendId).executable;
    if (envVar && typeof env[envVar] === 'string' && env[envVar].trim()) {
      try {
        const found = locate(command || env[envVar].trim(), { env, envVar });
        if (found?.executablePath) return { ...found, source: found.source ?? 'env', offPath: false };
      } catch {  }
    }
    if (!command) return undefined;
    try {
      return locate(command, { env });
    } catch {
      return undefined;
    }
  }

  #locateFast(backend, module, envSnapshot) {
    const located = this.#locateForBackend(backend.id, module, envSnapshot);
    if (located?.missingOverride) {
      const msg = `Configured executable not found: ${located.missingOverride}`;
      return {
        installed: false,
        cliFound: false,
        status: 'broken',
        executablePath: located.missingOverride,
        source: 'override',
        offPath: false,
        diagnostic: msg,
        hint: msg,
      };
    }
    let version = located?.packageVersion;
    if (!version && located?.executablePath && typeof module?.readPackageVersion === 'function') {
      try { version = module.readPackageVersion(located.shimTarget ?? located.executablePath) ?? undefined; } catch {  }
    }
    const locate = this.#registry.policy(backend.id).locate;
    if (locate) return locate(this.#dataRoot, located, version);
    if (located?.executablePath) {
      return {
        installed: false,
        cliFound: true,
        status: 'checking',
        executablePath: located.executablePath,
        source: located.source ?? 'path',
        offPath: Boolean(located.offPath),
        ...(version ? { version } : {}),
      };
    }
    return { installed: false, cliFound: false, status: 'not-installed' };
  }

  #normalizeDetection(backend, raw, { overridePath } = {}) {
    if (!raw || typeof raw !== 'object') {
      return { installed: false, status: 'broken', diagnostic: 'Invalid detection result' };
    }
    const out = { ...raw };
    if (typeof out.diagnostic === 'string') out.diagnostic = cleanAgentDiagnostic(out.diagnostic);
    if (!out.status) {
      if (out.installed === true) out.status = 'ready';
      else if (out.cliFound === true && this.#registry.policy(backend.id).component) out.status = 'needs-component';
      else if (out.cliFound === true) out.status = 'broken';
      else if (overridePath) out.status = 'broken';
      else out.status = 'not-installed';
    }
    if (overridePath) {
      out.source ??= 'override';
      out.executablePath ??= overridePath;
    }
    if (out.status === 'broken' && !out.diagnostic && out.hint) {
      out.diagnostic = cleanAgentDiagnostic(out.hint);
    }
    return out;
  }

  async #syncSettingsOnce() {
    if (this.#settingsSynced) return;
    try {
      const saved = await this.#settings.update();
      this.#idleMs = saved.idleMinutes * 60_000;
      this.#maxLive = saved.maxLive;
    } catch {  }
    this.#settingsSynced = true;
  }

  async listSnapshot({ locale, refresh = false, cwd = process.cwd(), only, mode } = {}) {
    if (only !== undefined && (!Array.isArray(only) || only.some(id => typeof id !== 'string' || !id || id.length > 128))) {
      throw new AgentError('bad-request', 'only must be an array of backend ids');
    }
    if (mode !== undefined && mode !== 'fast' && mode !== 'full') {
      throw new AgentError('bad-request', 'mode must be fast or full');
    }
    const { module, backends } = await this.#backends();
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    await this.#syncSettingsOnce();
    await this.#cliPaths.all().catch(() => {});
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');

    const fast = mode === 'fast';
    const probesAny = only === undefined || only.length > 0;

    let envSnapshot;
    if (probesAny) {
      const now = Date.now();
      const envRecentlyResolved = this.#cliEnv.lastResolvedAt > 0 && now - this.#cliEnv.lastResolvedAt < ENV_REFRESH_DEBOUNCE_MS;
      const shouldForceEnv = refresh && (only === undefined || fast || !envRecentlyResolved);
      if (shouldForceEnv) {
        this.#cliEnv.invalidate();
        module.invalidateScanCache?.();
      } else if (refresh) {
        module.invalidateScanCache?.();
      }
      envSnapshot = await this.#cliEnv.resolve({ refresh: shouldForceEnv }).catch(() => ({
        env: this.#cliEnv.cachedEnv(),
        loginPath: undefined,
      }));
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    }


    const rowsPromise = Promise.all([...backends.values()].map(async backend => {
      const features = describeHarness(this.#registry.policy(backend.id), {
        installable: !!(backend.distribution || installationOf(backend.id, module)),
        custom: this.#registry.policy(backend.id).custom, bundled: backend.bundled,
      });
      const enabled = !existsSync(this.#disabledFile(backend.id));
      const host = this.#host(backend.id, cwd, locale, undefined, { envSnapshot });
      const lang = host.locale();
      let cached = this.#detected.get(backend.id);
      const path = cached?.detection.executablePath;
      if (cached?.detection.installed && path && isAbsolute(path) && !existsSync(path)) {
        this.#invalidateDetection(backend.id);
        module.invalidateScanCache?.();
        cached = undefined;
      }
      const selected = only === undefined || only.includes(backend.id);
      const cacheFresh = cached !== undefined && !refresh && cached.cwd === cwd && cached.locale === lang
        && Date.now() - cached.at < DETECT_TTL_MS;
      let detection = backend.bundled ? (backend.distribution?.detect() ?? { installed: true, status: 'ready' }) : cached?.detection;
      if (!selected && cached && cached.locale !== lang && !backend.bundled) {
        const { hint, diagnostic, drift, ...facts } = cached.detection;
        detection = facts;
      }
      if (!enabled) {
        const found = detection ?? this.#locateFast(backend, module, envSnapshot);
        detection = { ...found, installed: found.installed || (found.cliFound && found.status === 'checking'), status: 'disabled' };
      } else if (selected && !cacheFresh && !backend.bundled) {
        if (fast) {
          detection = this.#locateFast(backend, module, envSnapshot);
          if (detection.status === 'checking' && cached?.detection.installed &&
              cached.detection.executablePath === detection.executablePath) {
            detection = { ...cached.detection, ...detection, installed: true };
          }
        } else {
          detection = await this.#detect(backend, host, { refresh, cwd, locale: lang, envSnapshot, module });
        }
      }
      const uninstall = backend.distribution?.uninstall() ?? uninstallPlan(backend.id, this.#dataRoot, undefined, module);
      const install = detection?.installed === false && detection?.status !== 'checking' && (backend.distribution
        ? { kind: 'bundled', version: 'APK' } : installationOf(backend.id, module));
      const apiKey = API_KEY_BACKENDS.has(backend.id) ? activeApiKey(this.#dataDir(backend.id), backend.id) : undefined;
      const activeChannel = activeChannelSummary(join(this.#dataRoot, 'model-channels.json'), id => this.#dataDir(id), backend.id);
      const oauth = detectOAuth(backend.id, {
        dataDir: this.#dataDir(backend.id),
        cachedStatus: this.#registry.policy(backend.id).cacheLogin ? this.#cachedLogin.get(backend.id) : undefined,
      }, this.#registry.policy(backend.id)).status;
      const overridePath = this.#cliPaths.getSync(backend.id);
      return {
        id: backend.id, features: { ...features, ...optional('nativePlugins', enabled && detection?.installed
          ? pluginManager(this.#registry.policy(backend.id).nativePlugins, detection.executablePath, this.#cliEnv.cachedEnv())?.actions
          : undefined) },
        label: backend.descriptor.label,
        ...optional('maintenance', this.#installing.get(backend.id)?.kind),
        ...optional('settingsPage', backend.descriptor.settingsPage),
        kind: this.#registry.policy(backend.id).kind,
        ...(this.#registry.policy(backend.id).custom ? { custom: true } : {}),
        ...(detection ?? { unknown: true }),
        ...(overridePath ? { overridePath } : {}),
        ...(this.#registry.policy(backend.id).loginInSession === false ? { loginInSession: false } : {}),
        ...(uninstall && { uninstallTarget: uninstall.target }),
        ...((!enabled || detection?.installed) && { enabled }),
        ...(install ? { install: { kind: install.kind, version: backend.distribution ? install.version : 'latest' } } : {}),
        ...(apiKey ? { apiKey } : {}),
        activeChannel,
        oauth,
        resumable: enabled && (this.#registry.policy(backend.id).kind === 'acp' ? detection?.installed === true : backend.catalog !== undefined),
      };
    }));

    const rows = await rowsPromise;
    for (const row of rows) {
      if (row.enabled === false && !row.install) continue;
      const target = versionTarget(row, module, this.#dataRoot, this.#cliEnv.cachedEnv());
      if (!target) continue;
      row.versioned = true;
      row.verifiedVersion = target.spec.version;
    }
    if (only?.length !== 0 && !fast) this.hive?.look();
    return { backends: rows };
  }

  async list(options = {}) {
    const { backends } = await this.listSnapshot(options);
    return backends;
  }

  async nativePlugin(id, action, target, catalog) {
    this.#checkEnabled(id);
    this.#available(id);
    const row = (await this.list({only:[id]})).find(row => row.id === id);
    if (!row?.features.nativePlugins?.some(item => item.id === action)) throw new AgentError('unsupported', 'Unsupported plugin action');
    const manager = pluginManager(this.#registry.policy(id).nativePlugins, row.executablePath,
      this.#privateEnv(id, this.#cliEnv.cachedEnv()));
    if (!manager) throw new AgentError('not-installed', 'Plugin manager unavailable');
    if (catalog === undefined) return manager.execute(action, target);
    if (action !== 'list' || !manager.actions.find(item => item.id === action)?.catalog?.includes(catalog))
      throw new AgentError('unsupported', 'Unsupported plugin catalog');
    const key = id + '/' + catalog;
    if (!this.#pluginLists.has(key)) {
      const pending = manager.catalog(catalog).finally(() => this.#pluginLists.delete(key));
      this.#pluginLists.set(key, pending);
    }
    return this.#pluginLists.get(key);
  }

  async launchArgs(backendId, args) {
    this.#checkEnabled(backendId);
    const { backends } = await this.#backends();
    if (!backends.has(backendId)) throw new AgentError('unknown-backend', 'unknown backend');
    if (args === undefined) return { args: await this.#launchArgs.get(backendId) ?? '' };
    this.#available(backendId);
    const value = await this.#launchArgs.set(backendId, args);
    this.#invalidateCatalog(backendId);
    this.#changed(backendId, true);
    return { args: value ?? '' };
  }

  async setBackendPath(backendId, rawPath, { locale, cwd = process.cwd() } = {}) {
    this.#checkEnabled(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    const { backends } = await this.#backends();
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (!backends.has(backendId)) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    this.#available(backendId);
    const overridePath = await this.#cliPaths.set(backendId, rawPath);
    if (this.#registry.policy(backendId).cacheLogin) this.#cachedLogin.delete(backendId);
    this.#invalidateDetection(backendId);
    this.#invalidateCatalog(backendId);
    this.#vendor?.invalidateScanCache?.();
    this.#cliEnv.invalidate();
    const { backends: rows } = await this.listSnapshot({ locale, cwd, refresh: true, only: [backendId] });
    this.#changed(backendId, true);
    return { backend: backendId, overridePath, item: rows.find(row => row.id === backendId) ?? null };
  }

  #invalidateDetection(id) {
    this.#registry.policy(id).invalidateUsage?.(this);
    clearTimeout(this.#detected.get(id)?.retry);
    this.#detected.delete(id);
    this.#detectSeq.set(id, (this.#detectSeq.get(id) ?? 0) + 1);
    for (const key of this.#detectPending.keys()) {
      if (key.startsWith(`${id}\0`)) this.#detectPending.delete(key);
    }
  }

  #probe(backend, host, { envSnapshot, module } = {}) {
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    const overridePath = this.#cliPaths.getSync(backend.id);
    const detecting = Promise.resolve()
      .then(() => backend.detect(host))
      .then(
        raw => this.#normalizeDetection(backend, raw, { overridePath }),
        error => {
          const message = cleanAgentDiagnostic(error?.message ?? String(error)) || 'detection failed';
          this.#logger?.warn?.(`agents: detection for ${backend.id} failed (${message})`);
          const located = this.#locateForBackend(backend.id, module, envSnapshot);
          return {
            installed: false,
            status: 'broken',
            ...(error?.code === 'ETIMEDOUT' && { timedOut: true }),
            diagnostic: message,
            hint: message,
            ...(located?.executablePath ? {
              cliFound: true,
              executablePath: located.executablePath,
              source: located.source ?? 'path',
              offPath: Boolean(located.offPath),
            } : {}),
            ...(located?.missingOverride ? {
              cliFound: false,
              executablePath: located.missingOverride,
              source: 'override',
              offPath: false,
            } : {}),
          };
        },
      )
      .finally(() => this.#detecting.delete(detecting));
    this.#detecting.add(detecting);
    const timeoutMs = this.#phone && this.#registry.policy(backend.id).kind === 'acp' ? PHONE_ACP_DETECT_TIMEOUT_MS : DETECT_TIMEOUT_MS;
    return withTimeout(detecting, timeoutMs, TIMED_OUT).then(result => {
      if (result !== TIMED_OUT) return result;
      const located = this.#locateForBackend(backend.id, module, envSnapshot);
      return {
        installed: false,
        status: 'broken',
        hint: 'detection timed out',
        diagnostic: 'Detection timed out',
        ...(located?.executablePath ? {
          cliFound: true,
          executablePath: located.executablePath,
          source: located.source ?? 'path',
          offPath: Boolean(located.offPath),
        } : {}),
        ...(located?.missingOverride ? {
          cliFound: false,
          executablePath: located.missingOverride,
          source: 'override',
          offPath: false,
        } : {}),
      };
    });
  }

  #detect(backend, host, { refresh = false, cwd, locale, envSnapshot, module }) {
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    const key = `${backend.id}\0${cwd}\0${locale}`;
    const existing = refresh ? undefined : this.#detectPending.get(key);
    if (existing !== undefined) return existing;
    const seq = (this.#detectSeq.get(backend.id) ?? 0) + 1;
    this.#detectSeq.set(backend.id, seq);
    const pending = this.#probe(backend, host, { envSnapshot, module }).then(raw => {
      const previous = this.#detected.get(backend.id);
      const detection = probeHealth(raw, previous?.detection, this.#registry.policy(backend.id), this.#dataRoot);
      if (!this.#disposed && this.#detectSeq.get(backend.id) === seq) {
        clearTimeout(previous?.retry);
        const entry = { at: Date.now(), cwd, locale, detection };
        this.#detected.set(backend.id, entry);
        if (detection.status === 'degraded') {
          entry.delay = Math.min((previous?.delay ?? 2500) * 2, DETECT_TTL_MS);
          entry.retry = setTimeout(() => {
            if (this.#disposed || this.#detectSeq.get(backend.id) !== seq) return;
            void this.list({ only: [backend.id], refresh: true, cwd, locale })
              .catch(error => this.#logger?.warn?.('agents: retry failed: ' + cleanAgentDiagnostic(error.message)));
          }, entry.delay);
          entry.retry.unref?.();
        }
        if ((previous?.detection.status === 'degraded') !== (detection.status === 'degraded'))
          this.#changed(backend.id, detection.status !== 'degraded');
      }
      return detection;
    }).finally(() => {
      if (this.#detectPending.get(key) === pending) this.#detectPending.delete(key);
    });
    this.#detectPending.set(key, pending);
    return pending;
  }

  async customAgents() { return (await this.#custom.list()).map(customAgentRow); }

  async addCustomAgent(raw) {
    const { module, backends } = await this.#backends();
    const spec = await this.#custom.add(raw);
    const wrapped = this.#wrapCustomSpec(module, spec);
    const backend = module.createAcpBackend(wrapped, spec.key);
    this.#registry.register(backend);
    this.#changed(backend.id, true);
    return customAgentRow(spec);
  }

  async removeCustomAgent(id) {
    const { backends } = await this.#backends();
    await this.#custom.remove(id);
    await rm(this.#disabledFile(id), { force: true });
    await this.state.preferences({ defaultAgent: null }, id);
    backends.delete(id);
    this.#specs.delete(id);
    this.#baseCommands.delete(id);
    cleanChannelHome(this.#dataRoot, id);
    this.#invalidateDetection(id);
    this.#invalidateCatalog(id);
    this.#changed(id, true);
  }

  async apiKeys(backendId) {
    return listApiKeys((await this.#backends()).module, backendId, this.#dataDir(backendId), this.#debug);
  }

  async saveApiKey(backendId, raw) {
    return this.#changeApiKeys(backendId, (module, dir) => saveApiKey(module, backendId, dir, raw, this.#debug));
  }

  async useApiKey(backendId, id) {
    return this.#changeApiKeys(backendId, (module, dir) => useApiKey(module, backendId, dir, id, this.#debug));
  }

  async removeApiKey(backendId, id) {
    return this.#changeApiKeys(backendId, (module, dir) => removeApiKey(module, backendId, dir, id, this.#debug));
  }

  async #changeApiKeys(backendId, change) {
    const result = await change((await this.#backends()).module, this.#dataDir(backendId));
    this.#invalidateDetection(backendId);
    this.#invalidateCatalog(backendId);
    this.#changed(backendId, true);
    return result;
  }

  #liveCount(backendId) {
    let count = 0;
    for (const live of this.#live.values()) if (live.backendId === backendId) count += 1;
    return count;
  }

  #hasLiveGateway(backendId) {
    for (const live of this.#live.values()) {
      if (live.backendId === backendId && live.viaGateway === true) return true;
    }
    return false;
  }

  #prunePinnedGatewayRoute(backendId) {
    if (!this.#pinnedGatewayRoutes.has(backendId) || this.#hasLiveGateway(backendId)) return;
    this.#pinnedGatewayRoutes.delete(backendId);
    this.#gateway?.notifyRouteChange(backendId);
  }

  #installedOnDisk(id) {
    const policy = this.#registry.policy(id);
    if (policy.managedLogin && !policy.authenticate) return this.#login.installed(id);
    const command = this.#cliPaths.getSync(id) ?? this.#specs.get(id)?.command;
    if (!command) return false;
    const env = this.#cliEnv.cachedEnv();
    if (typeof this.#vendor?.locateExecutable === 'function') {
      try { return Boolean(this.#vendor.locateExecutable(command, { env })); } catch {  }
    }
    return commandExistsOnPath(command, env);
  }

  #targetView(id, backend, active, gatewayActive) {
    const detection = this.#detected.get(id)?.detection;
    const oauth = detectOAuth(id, {
      dataDir: this.#dataDir(id),
      cachedStatus: this.#registry.policy(id).cacheLogin ? this.#cachedLogin.get(id) : undefined,
    }, this.#registry.policy(id));
    return {
      backend: id,
      label: backend.descriptor.label,
      installed: !existsSync(this.#disabledFile(id)) && (detection?.installed ?? this.#installedOnDisk(id)),
      mode: this.#registry.policy(id).multiple ? 'many' : 'one',
      active,
      account: detection?.auth ?? 'unknown',
      oauth: oauth.status,
      ...(oauth.detail ? { oauthDetail: oauth.detail } : {}),
      nativeProtocol: nativeProtocolOf(id),
      requiresModel: channelAdapter(id)?.requiresModel,
      anyEndpoint: channelAdapter(id)?.anyEndpoint,
      channelEffortLevels: this.#registry.policy(id).channelEffortLevels,
      gatewayActive,
      liveCount: this.#liveCount(id),
    };
  }

  async #loadGatewayModule() {
    this.#gatewayModule ??= Promise.resolve().then(() => this.#gatewayFactory()).catch(error => {
      this.#gatewayModule = undefined;
      throw error;
    });
    return this.#gatewayModule;
  }

  async #ensureGateway(endpointBackendId) {
    const gwModule = await this.#loadGatewayModule();
    if (!this.#gateway) {
      const slugOf = gwModule.backendSlugFor ?? channelHomeSlug;
      this.#gateway = gwModule.createChannelGateway({
        extensions: this.#registry.extensions,
        resolveRoute: slug => this.#gatewaySessions.resolve(slug, base => this.#resolveGatewayRoute(base, slugOf)),
        log: this.#debug,
      });
    }
    await this.#gateway.ensureStarted();
    return endpointBackendId ? this.#gateway.endpointFor(endpointBackendId) : this.#gateway;
  }

  #resolveGatewayRoute(slug, slugOf) {
    if (!this.#vendor || typeof this.#vendor.fileChannelTokens !== 'function') return null;
    const channels = this.#getChannels(this.#vendor);
    for (const backendId of targetIdsOf(this.#registry.backends)) {
      if (slugOf(backendId) !== slug) continue;
      const resolved = channels.resolveForBackend(backendId);
      if (resolved?.channel.transport === 'gateway') {
        return {
          backendId,
          channel: resolved.channel,
          token: resolved.token,
          fallbacks: resolved.fallbacks,
          nativeProtocol: nativeProtocolOf(backendId),
        };
      }
      const pinned = this.#pinnedGatewayRoutes.get(backendId);
      if (pinned && this.#hasLiveGateway(backendId)) return pinned;
      this.#pinnedGatewayRoutes.delete(backendId);
      return null;
    }
    return multiProviderRoute(channels, slug, slugOf);
  }

  gatewayStatus() {
    if (!this.#gateway) return { running: false, host: '127.0.0.1', port: 0, routes: [] };
    return this.#gateway.status();
  }

  async channels() {
    return this.#channelOp(async (channels, backends) => {
      const targetIds = targetIdsOf(backends);
      const { channels: rows, activeByBackend, gatewayByBackend } = await channels.snapshot(targetIds);
      return {
        channelEffortLevels: [...new Set(targetIds.flatMap(id => this.#registry.policy(id).channelEffortLevels ?? []))],
        channels: rows.map(row => ({
          ...row, modelOptions: Object.fromEntries(row.uses.map(id => [id, channelOptions(this.#registry.policy(id), row)])),
        })),
        targets: targetIds.map(id => this.#targetView(id, backends.get(id), activeByBackend[id] ?? null, gatewayByBackend[id] === true)),
        gateway: this.gatewayStatus(),
      };
    });
  }

  saveChannel(raw) {
    return this.#changeChannels(async (channels, backends) => {
      const result = await channels.save(raw, {
        targetIds: targetIdsOf(backends),
        ensureGateway: target => this.#ensureGateway(target),
      });
      for (const backendId of result.channel?.uses ?? []) {
        this.#gateway?.notifyRouteChange(backendId);
        if (this.#registry.policy(backendId).multiple) this.#gateway?.notifyRouteChange(`${backendId}:${result.channel.id}`);
      }
      return result;
    });
  }

  async useChannel(id, backendId, on, { restartLive = false } = {}) {
    const livesBefore = [...this.#live.values()].filter(live => live.backendId === backendId);
    const outcome = await this.#changeChannels(async (channels, backends) => {
      const targetIds = targetIdsOf(backends);
      const prevResolved = !this.#registry.policy(backendId).multiple ? channels.resolveForBackend(backendId) : null;
      const prevGatewayRoute = prevResolved?.channel.transport === 'gateway'
        ? {
            backendId,
            channel: prevResolved.channel,
            token: prevResolved.token,
            fallbacks: prevResolved.fallbacks,
            nativeProtocol: nativeProtocolOf(backendId),
          }
        : null;
      const used = await channels.use(id, backendId, on, {
        targetIds,
        ensureGateway: target => this.#ensureGateway(target),
      });
      const { channels: rows, activeByBackend, gatewayByBackend } = await channels.snapshot(targetIds);
      if ((await this.state.preferences()).defaults[backendId]?.model)
        await this.state.preferences({ backend: backendId, model: null });
      const nowGateway = gatewayByBackend[backendId] === true;
      let keptPinnedRoute = false;
      if (!this.#registry.policy(backendId).multiple) {
        if (nowGateway || restartLive) {
          this.#pinnedGatewayRoutes.delete(backendId);
        } else if (this.#hasLiveGateway(backendId)) {
          if (prevGatewayRoute) this.#pinnedGatewayRoutes.set(backendId, prevGatewayRoute);
          keptPinnedRoute = this.#pinnedGatewayRoutes.has(backendId);
        } else {
          this.#pinnedGatewayRoutes.delete(backendId);
        }
      }
      if (!keptPinnedRoute) this.#gateway?.notifyRouteChange(backendId);
      if (this.#registry.policy(backendId).multiple && id) this.#gateway?.notifyRouteChange(`${backendId}:${id}`);
      return {
        channel: used.channel,
        channelEffortLevels: [...new Set(targetIds.flatMap(id => this.#registry.policy(id).channelEffortLevels ?? []))],
        channels: rows.map(row => ({
          ...row, modelOptions: Object.fromEntries(row.uses.map(id => [id, channelOptions(this.#registry.policy(id), row)])),
        })),
        targets: targetIds.map(tid => this.#targetView(tid, backends.get(tid), activeByBackend[tid] ?? null, gatewayByBackend[tid] === true)),
        nowGateway,
      };
    });
    const canHotSwitch = livesBefore.length > 0
      && !this.#registry.policy(backendId).multiple
      && outcome.nowGateway
      && livesBefore.every(live => live.viaGateway === true);
    let hotSwitched = false;
    let restartRequired = false;
    let closedLive = 0;
    if (canHotSwitch) {
      hotSwitched = true;
    } else if (livesBefore.length > 0) {
      if (restartLive) {
        this.#pinnedGatewayRoutes.delete(backendId);
        closedLive = (await this.closeAll(backendId)).closed;
      } else {
        restartRequired = true;
      }
    }
    const targets = closedLive > 0
      ? outcome.targets.map(target => (target.backend === backendId ? { ...target, liveCount: this.#liveCount(backendId) } : target))
      : outcome.targets;
    return {
      ...(outcome.channel ? { channel: outcome.channel } : {}),
      channels: outcome.channels,
      targets,
      gateway: this.gatewayStatus(),
      hotSwitched,
      restartRequired,
      closedLive,
    };
  }

  removeChannel(id) {
    return this.#changeChannels(async (channels, backends) => {
      const result = await channels.remove(id, { targetIds: targetIdsOf(backends) });
      for (const [backendId, pinned] of this.#pinnedGatewayRoutes) {
        if (pinned.channel.id === id) {
          this.#pinnedGatewayRoutes.delete(backendId);
        } else if (pinned.fallbacks?.some(fb => fb.channel.id === id)) {
          pinned.fallbacks = pinned.fallbacks.filter(fb => fb.channel.id !== id);
        }
      }
      for (const backendId of targetIdsOf(backends)) {
        this.#gateway?.notifyRouteChange(backendId);
        if (this.#registry.policy(backendId).multiple) this.#gateway?.notifyRouteChange(`${backendId}:${id}`);
      }
      return result;
    });
  }

  channelRoute(id, route) {
    return this.#channelOp((channels, backends) => channels.bindRoute(id, route, { targetIds: targetIdsOf(backends) }));
  }

  async channelModels(raw) {
    return { models: await listChannelModels(await this.#channelOp(channels => channels.modelSource(raw)), { extensions: this.#registry.extensions }) };
  }

  async testChannel(raw) {
    const source = await this.#channelOp(channels => channels.testSource(raw));
    const gwModule = await this.#loadGatewayModule();
    const provider = this.#registry.extensions.provider(source.protocol, source.baseUrl);
    return gwModule.probeChannel(provider ? { ...source, provider } : source);
  }

  #channelOp(run) {
    const op = this.#channelOps.then(async () => {
      const { module, backends } = await this.#backends();
      return run(this.#getChannels(module), backends);
    });
    this.#channelOps = op.catch(() => {});
    return op;
  }

  async #changeChannels(run) {
    try { return await this.#channelOp(run); }
    finally {
      for (const id of targetIdsOf(this.#registry.backends)) {
        this.#invalidateDetection(id);
        this.#invalidateCatalog(id);
      }
      this.#changed(undefined, true);
    }
  }

  async setBackendEnabled(backendId, enabled) {
    return this.#removeOrToggle(backendId, { enabled });
  }

  async uninstall(backendId, target, onProgress) {
    return this.#removeOrToggle(backendId, { target, onProgress });
  }

  async #removeOrToggle(backendId, { target, enabled, onProgress }) {
    const { module, backends } = await this.#backends();
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (!backends.has(backendId)) throw new AgentError('unsupported', 'Unknown agent');
    if (this.#installing.has(backendId)) throw new AgentError('agent-busy', 'Agent maintenance in progress');
    const job = { kind: enabled === undefined ? 'uninstall' : 'availability', removing: true, listeners: new Set(onProgress ? [onProgress] : []) };
    this.#maintenanceRevision++;
    this.#installing.set(backendId, job);
    this.#changed(backendId);
    job.promise = this.#drainOperations(backendId).then(async () => {
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
      if (this.#liveCount(backendId) || this.#login.signingIn(backendId)) {
        throw new AgentError('agent-busy', 'Close active sessions and finish sign-in first');
      }
      await this.#registry.resting(backendId);
      const adapter = backends.get(backendId);
      const plan = adapter.distribution?.uninstall() ?? uninstallPlan(backendId, this.#dataRoot, undefined, module);
      if (enabled !== undefined) {
        try {
          if (enabled) await rm(this.#disabledFile(backendId), { force: true });
          else {
            await this.#registry.stop(backendId);
            await mkdir(join(this.#dataRoot, 'disabled-agents'), { recursive: true, mode: 0o700 });
            await writeFile(this.#disabledFile(backendId), '', { mode: 0o600 });
          }
        } catch { throw new AgentError('agent-setting-failed', 'Cannot save agent availability'); }
        this.#invalidateCatalog(backendId);
        this.#invalidateDetection(backendId);
        if (!enabled) await this.state.preferences({ defaultAgent: null }, backendId);
        return { enabled };
      }
      if (!plan || plan.target !== target) throw new AgentError('uninstall-unavailable', 'Installation changed or not managed');
      try {
        await this.#registry.stop(backendId);
        await adapter.focus?.(false);
        await plan.remove(AbortSignal.any([this.#stopInstall.signal, AbortSignal.timeout(60000)]));
        await rm(this.#disabledFile(backendId), { force: true });
        this.#registry.policy(backendId).afterRemove?.(module);
        await this.state.preferences({ defaultAgent: null }, backendId);
        return { removed: true };
      } catch (error) {
        throw new AgentError('uninstall-failed', cleanAgentDiagnostic(error.message));
      } finally {
        this.#cliEnv.invalidate();
        module.invalidateScanCache?.();
        this.#invalidateDetection(backendId);
        this.#invalidateCatalog(backendId);
      }
    }).finally(() => {
      this.#installing.delete(backendId);
      this.#maintenanceRevision++;
      this.#changed(backendId, true);
    });
    if (job.kind === 'uninstall') trackMaintenance(backends.get(backendId), job, this.notifications?.events);
    return job.promise;
  }

  async startNetwork() {
    const network = new HostNetwork(this.#dataRoot, this.#cliEnv, () => this.state.changed());
    await network.start();
    this.#network = network;
    void this.mcpAccess?.restore?.().catch(() => this.#debug('Local MCP restore failed'));
  }

  async network({ action = 'read', settings }) {
    if (!this.#network) throw new AgentError('unsupported', 'Network settings require a Host daemon.');
    if (!['apply', 'test', 'read'].includes(action)) throw new AgentError('bad-request', 'Unknown network action.');
    if (action === 'apply') {
      if (this.busy) throw new AgentError('agent-busy', 'Wait for active turns and maintenance to finish before changing the Host network.');
      this.#applyingNetwork = true;
      try {
        const ids = new Set([...this.#live.values()].map(live => live.backendId));
        for (const id of this.#registry.backends.keys()) await this.#registry.resting(id);
        await this.#network.apply(settings);
        for (const id of this.#registry.backends.keys()) this.#registry.policy(id).invalidateUsage?.(this);
        this.#updates = new HarnessUpdates();
        await this.mcpAccess?.refreshNetwork?.();
        const changes = [...ids].map(id => this.#reserve({ id }, this.#vendor, { kind: 'network', listeners: new Set() }));
        const failed = (await Promise.allSettled(changes)).find(result => result.status === 'rejected');
        if (failed) throw failed.reason;
      } finally { this.#applyingNetwork = false; }
    }
    return this.#network.read(action === 'test');
  }

  #available(id) {
    if (this.#installing.has(id)) throw new AgentError('agent-busy', 'Agent maintenance in progress');
  }

  get maintenanceRevision() { return this.#maintenanceRevision; }

  async versions(backend) {
    const rows = await this.list({ only: [backend], refresh: true });
    return this.#updates.versions(rows.find(row => row.id === backend), this.#vendor, this.#dataRoot, this.#cliEnv.cachedEnv());
  }

  async updates(backend, refresh, ifRevision) {
    const revision = this.#maintenanceRevision;
    if (!refresh && ifRevision === revision) return { revision };
    const rows = await this.list({ only: backend ? [backend] : undefined, refresh });
    const env = this.#cliEnv.cachedEnv();
    const updates = await Promise.all(rows.filter(row => row.enabled !== false && !row.features.bundled && (row.installed || this.#installing.has(row.id)) && (!backend || row.id === backend)).map(async row => {
      const checked = await this.#updates.check(row, this.#vendor, this.#dataRoot, env, refresh);
      this.notifications?.events.update(row, checked?.info);
      const job = this.#installing.get(row.id);
      return { backend: row.id, ...checked?.info, ...(job && { maintenance: job.kind ?? 'uninstall' }) };
    }));
    return { revision, updates };
  }

  #resting(id) {
    const lives = [...this.#live.values()].filter(live => live.backendId === id);
    requireResting(lives);
    return lives;
  }

  async #maintain(backend, module, job) {
    const id = backend.id;
    await this.#drainOperations(id);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (!job.recover) this.#resting(id);
    await this.#registry.resting(id);
    const login = job.kind === 'login';
    const network = job.kind === 'network';
    const reload = job.kind === 'reload' || network;
    const progress = event => {
      job.progress = event;
      this.state.changed();
      for (const listener of job.listeners) listener(event);
    };
    let row, update, sync;
    const policy = this.#registry.policy(id);
    const choosingVersion = job.kind === 'version' || job.kind === 'verified';
    if (!network && !login && (choosingVersion || job.kind === 'update' || reload || module.checkInstalledBeforeInstall || existsSync(this.#disabledFile(id)))) {
      const rows = await this.list({ only: [id], refresh: true });
      row = rows.find(item => item.id === id);
      if (row?.enabled === false && !(row.install && (job.kind === 'install' || choosingVersion))) this.#checkEnabled(id);
      if (!row || ((job.kind === 'update' || reload) && !row.installed))
        throw new AgentError('update-unavailable', 'The selected installation changed.');
      const env = this.#cliEnv.cachedEnv();
      if (job.kind === 'install' && row.installed && !backend.distribution)
        throw new AgentError('update-unavailable', 'Already installed. Check for updates before updating.');
      if (choosingVersion) update = await this.#updates.versions(row, module, this.#dataRoot, env, job.version, job.kind === 'verified');
      if (job.kind === 'update') update = await this.#updates.plan(row, module, this.#dataRoot, env, job.version);
    }
    if (!network && policy.inspect) {
      sync = await policy.inspect({
        login: login && this.#login, row, module, phone: this.#phone, kind: job.kind,
        env: this.#cliEnv.cachedEnv(), args: launchOptions(id, this.#launchArgs.getSync(id), this.#registry.policy(id)).launchArgs,
        locate: () => this.#locateForBackend(id, module)?.executablePath, signal: this.#stopInstall.signal,
      });
    }
    if (login && !await job.authenticate()) return;
    if (login) await this.#registry.resting(id);
    const lives = job.recover
      ? [...this.#live.values()].filter(live => live.backendId === id && live.session.needsReconnect && sessionResting(live))
      : this.#resting(id);
    return replaceSessions({
      lives, progress,
      ...this.#recovery(),
      stop: job.recover ? undefined : () => this.#registry.stop(id),
      run: async () => {
        const result = login || reload ? { ok: true } : await this.#installBackend(backend, module, job, update);
        if (result.ok) await sync?.({ login, reload, progress });
        return result;
      },
    });
  }

  #reserve(backend, module, job) {
    const id = backend.id;
    this.#available(id);
    this.#installing.set(id, job);
    this.#maintenanceRevision++;
    this.#changed(id);
    job.promise = this.#maintain(backend, module, job).finally(() => {
      this.#invalidateDetection(id);
      this.#invalidateCatalog(id);
      this.#installing.delete(id);
      this.#maintenanceRevision++;
      this.#changed(id, true);
      if (!this.#idleMs || this.#live.size > this.#maxLive) this.#reap();
    });
    if (job.kind !== 'network') trackMaintenance(backend, job, this.notifications?.events);
    return job.promise;
  }

  async install(backendId, onProgress, kind = 'install', version) {
    const { module, backends } = await this.#backends();
    const backend = backends.get(backendId);
    if (!backend || (kind !== 'install' && (backend.bundled || this.#registry.policy(backendId).bundled)) || (kind === 'install' && !backend.distribution && !installationOf(backendId, module)))
      throw new AgentError('unsupported', backendId + ' has nothing to install');
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    let job = this.#installing.get(backendId);
    if (job && (job.kind !== kind || job.version !== version)) this.#available(backendId);
    if (!job) {
      job = { kind, version, listeners: new Set() };
      this.#reserve(backend, module, job);
    }
    if (onProgress) {
      job.listeners.add(onProgress);
      if (job.progress) onProgress(job.progress);
    }
    try { return await job.promise; }
    finally { job.listeners.delete(onProgress); }
  }
  async #installBackend(backend, module, job, update) {
    if (backend.distribution) {
      try { return await backend.distribution.install(); }
      catch (error) { throw new AgentError('install-failed', cleanAgentDiagnostic(error.message)); }
      finally { this.#invalidateDetection(backend.id); }
    }
    const result = await installAgent(backend.id, module, this.#dataRoot, {
      signal: this.#stopInstall.signal,
      installTimeoutMs: this.#installTimeoutMs, update,
      verify: async () => {
        this.#cliEnv.invalidate();
        module.invalidateScanCache?.();
        const envSnapshot = await this.#cliEnv.resolve({ refresh: true }).catch(() => undefined);
        return this.#probe(backend, this.#host(backend.id, process.cwd(), undefined, undefined, { envSnapshot }), { envSnapshot, module });
      },
      onProgress: progress => {
        if (progress.stage === 'output') this.#logger?.debug?.(`agents[${backend.id}] install: ${progress.text}`);
        job.progress = progress;
        this.state.changed();
        for (const listener of job.listeners) listener(progress);
      },
    });
    if (result.ok && !this.#disposed) this.#registry.policy(backend.id).afterInstall?.(module, this.#dataRoot);
    return result;
  }

  async image(key, id) {
    const live = this.#live.get(key);
    const ref = live?.images.get(id);
    if (ref) return ref;
    if (!key?.includes('/')) throw new AgentError('not-live', 'Invalid session key');
    if (typeof id !== 'string' || !id || /#missing-\d+$/.test(id)) throw new AgentError('not-found', 'Image not found');
    const source = (await this.#library.ready()).get(key);
    const cwd = live?.session.cwd ?? source?.cwd ?? await this.workspaceRoot(key);
    if (!cwd) throw new AgentError('not-found', 'Image not found');
    return this.#catalogImage(key, id, source, cwd);
  }

  async #catalogImage(key, id, source, cwd) {
    const slash = key.indexOf('/');
    const backendId = key.slice(0, slash);
    const sessionId = source?.nativeId ?? key.slice(slash + 1);
    this.#checkEnabled(backendId);
    const backend = (await this.#backends()).backends.get(backendId);
    const ref = await this.#registry.policy(backendId).image?.(sessionId, id);
    if (ref) return ref;
    const page = await backend?.catalog?.preview?.(sessionId, { cwd, limit: Number.MAX_SAFE_INTEGER });
    for (const event of page?.events ?? []) {
      if (event.type !== 'user.message') continue;
      const image = event.images?.find(img => img.id === id);
      if (image) return image;
    }
    throw new AgentError('not-found', 'Image not found');
  }

  async organize(backendId, sessionId, { action, value, through }) {
    const backend = (await this.#backends()).backends.get(backendId);
    if (!backend) throw new AgentError('unknown-backend','Unknown backend');
    const key = (await this.#library.ready()).resolve(backendId,sessionId);
    sessionId = key.slice(backendId.length + 1);
    this.#library.get(key);
    if (action === 'fork') {
      if (typeof value !== 'string' || !value.trim() || (through !== undefined && (typeof through !== 'string' || !through))) {
        throw new AgentError('bad-request', 'Invalid fork title or reply');
      }
      if (!this.#live.has(key)) {
        const cwd = await this.workspaceRoot(key);
        if (!cwd) throw new AgentError('not-found', 'Source session not found');
        await this.start({ backendId, target: { kind: 'resume', sessionId, cwd } });
      }
      const live = this.#require(key);
      const caps = live.session.capabilities;
      if (!sessionResting(live)) throw new AgentError('session-active', 'Finish this turn before branching');
      const cwd = live.session.cwd;
      let created, events;
      if (caps.fork) {
        const { forkAnchor, matchesReply } = this.#registry.policy(backendId);
        const boundary = replyBoundary(logOf(live), through, matchesReply);
        const anchor = forkAnchor ? forkAnchor(boundary.user, boundary.reply) : boundary.reply.anchor;
        if (!anchor) throw new AgentError('reply-unavailable', 'This reply has no native fork anchor');
        created = await caps.fork.fork(anchor, value);
        events = boundary.events;
      } else if (caps.forkSession && through === undefined) {
        created = await caps.forkSession(value);
        events = logOf(live);
      } else throw new AgentError('unsupported', 'Agent does not support this fork operation');
      const id = created.sessionId;
      const fork = { id, cwd, title: value };
      const layouts = Object.fromEntries(events.filter(e => e.type === 'user.message' && e.images?.length)
        .map(e => [e.id, { marks: e.imageMarks ?? e.images.map((_, i) => [Buffer.byteLength(e.text), i + 1]), ids: e.images.map(img => img.id) }]));
      await this.#library.update(backendId + '/' + id, row => ({ ...row, forkTitle: value, layouts }));
      this.#invalidateCatalog(backendId);
      this.#changed(backendId, true);
      return fork;
    }
    const deletion = action === 'delete' ? this.#sessionDeletion(backendId) : null;
    const operation = action === 'archived' ? 'archive' : action;
    if (!this.#live.has(key) && action !== 'pinned' && action !== 'delete' &&
        !backend.catalog?.[operation] && backend.catalog?.actions?.()[operation]) {
      const cwd = await this.workspaceRoot(key);
      if (!cwd) throw new AgentError('not-found', 'Source session not found');
      await this.start({ backendId, target: { kind: 'resume', sessionId, cwd } });
    }
    const edit = async () => {
      const live = this.#live.get(key);
      const catalog = backend.catalog;
      const caps = live?.session.capabilities;
      const id = live?.session.ref.sessionId ?? this.#library.get(key)?.nativeId ?? sessionId;
      const unsupported = () => { throw new AgentError('unsupported', 'Agent does not support ' + action); };
      const idle = () => {
        if (live && !sessionResting(live)) throw new AgentError('session-active','Finish or stop the current turn first');
      };
      const row = await this.#library.edit(key, action, value, {
        rename: title => caps?.rename ? caps.rename.rename(title) : catalog?.rename ? catalog.rename(id, title, live?.session.cwd) : unsupported(),
        archive: async archived => {
          idle();
          if (caps?.archiveSession) await caps.archiveSession(archived);
          else if (catalog?.archive) await catalog.archive(id, archived, live?.session.cwd);
          else unsupported();
          if (archived && live) await this.close(key);
        },
        remove: async () => {
          idle();
          if (caps?.deleteSession) await caps.deleteSession();
          else if (catalog?.delete) await catalog.delete(id, live?.session.cwd);
          else if (deletion?.accepts(id) && !(live && deletion.offlineOnly)) {
            const env = this.#privateEnv(backendId, this.#cliEnv.cachedEnv());
            if (live) await this.close(key);
            await deletion.remove(id, env, catalog);
          } else unsupported();
          if (this.#live.has(key)) await this.close(key);
          this.#closedLogs.delete(key);
          this.#mcpKeys.delete(key);
        },
      });
      if (action === 'rename' && live) {
        live.titles.observe(titleEvent(row.title));
        this.#publish(live,[titleEvent(row.title)]);
      }
      this.#invalidateCatalog(backendId);
      this.#changed(backendId, true);
      return { deleted:!!row.deleted, title:row.title, archived:!!row.archived, pinned:!!row.pinned };
    };
    return this.#serialize(backendId, key, edit);
  }

  #drainOperations(backendId) {
    return Promise.all([...this.#operations.values()]
      .filter(job => !backendId || job.backendId === backendId).map(job => job.done));
  }

  #serialize(backendId, key, run, share = false) {
    const prior = this.#operations.get(key);
    if (share && prior?.share) return prior.result;
    const result = (prior?.done ?? Promise.resolve()).then(run);
    const finish = () => {
      if (this.#operations.get(key) === job) this.#operations.delete(key);
    };
    const job = { backendId, share, result, done: result.then(finish, finish) };
    this.#operations.set(key, job);
    return result;
  }

  async preview(backendId, sessionId, options) {
    const page = await this.#preview(backendId, sessionId, options);
    if (page) {
      page.events = this.#registry.normalize(backendId, page.events);
      const key = backendId + '/' + sessionId;
      const record = this.#live.get(key) ?? this.#closedLogs.get(key) ?? {};
      const links = record.sandbox ??= new SandboxLinks();
      for (const event of page.events) links.accept(event);
      if (links.files.size && !this.#live.has(key)) this.#rememberWorkspace(key, record);
    }
    return page;
  }

  async #preview(backendId, sessionId, { cwd, limit, before } = {}) {
    this.#checkEnabled(backendId);
    const backend = (await this.#backends()).backends.get(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    const key = backendId + '/' + sessionId;
    const record = (await this.#library.ready()).get(key);
    if (!backend.catalog?.preview) throw new AgentError('unsupported', 'Cannot preview this session');
    const nativeId = record?.nativeId ?? sessionId;
    const load = () => backend.catalog.preview(nativeId, { cwd, limit: limit ?? Number.MAX_SAFE_INTEGER });
    const { preview: read } = this.#registry.policy(backendId);
    const preview = await (read ? read(nativeId, { limit, before }, load) : load());
    if (preview === undefined) return null;
    const events = this.#library.project(key, preview.events, { history: true, first: !preview.next })
      .map(event => (IMAGE_EVENTS.has(event.type) && event.images?.length ? { ...event, images: event.images.map(imageOf) } : event));
    if (preview.paginated) return { events, hasEarlier: preview.hasEarlier, next: preview.next };
    if (before > events.length) throw new AgentError('bad-request', 'stale preview cursor');
    const end = before ?? events.length;
    let from = end, bytes = 0;
    while (from > 0) {
      bytes += Buffer.byteLength(JSON.stringify(events[from - 1])) + 1;
      if (bytes > 3 * 1024 * 1024 && from < end) break;
      from--;
    }
    return { events: events.slice(from, end), hasEarlier: preview.hasEarlier || from > 0, ...(from && { next: from }) };
  }

  async sessions(backendId, { cwd, locale, cached = false, onRefresh, onCached, signal } = {}) {
    this.#checkEnabled(backendId);
    const backend = (await this.#backends()).backends.get(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    await this.#library.ready();
    const deletion = this.#sessionDeletion(backendId);
    const decorate = rows => {
      const present = new Map(rows.map(row => [row.id, row]));
      const active = [];
      for (const live of this.#live.values()) {
        if (live.backendId !== backendId || (cwd && live.session.cwd !== cwd)) continue;
        const nativeId = live.session.ref.sessionId;
        const id = live.key.slice(backendId.length + 1);
        const saved = present.get(nativeId);
        if (id !== nativeId) present.delete(nativeId);
        const running = !!live.activeTurn || ['running', 'requires-action'].includes(live.session.status);
        if (!saved && !running && !live.firstInput) continue;
        if (id === nativeId && saved?.title && !running && !live.title) continue;
        present.delete(id);
        const preferSaved = id === nativeId && live.titleSource === 'generated' && saved?.title && !['fallback', 'prompt'].includes(saved.titleSource);
        active.push({ ...saved, id, cwd: live.session.cwd, title: preferSaved ? saved.title : live.title || saved?.title || live.firstInput || '',
          titleSource: preferSaved || !live.title ? saved?.titleSource : live.titleSource,
          updatedAt: running ? live.lastActive : saved?.updatedAt ?? live.lastActive, running });
      }
      return this.#library.list(backendId, cwd, [...active.sort((a,b) => b.updatedAt - a.updatedAt), ...present.values()])
        .map(row => {
          const key = backendId + '/' + row.id;
          const live = this.#live.get(key);
          const native = live?.session.ref.sessionId ?? this.#library.get(key)?.nativeId ?? row.id;
          return { ...row, ...this.#sessionActions(backendId, native, live?.session.capabilities, deletion) };
        });
    };
    const scope = cwd || null;
    let scopes = this.#catalogs.get(backendId);
    if (onCached && scopes?.get(scope)?.rows) onCached(decorate(scopes.get(scope).rows));
    if (onCached && backend.catalog === undefined && this.#registry.policy(backendId).kind === 'acp') {
      await this.list({ only: [backendId] });
      scopes = this.#catalogs.get(backendId);
    }
    if (backend.catalog === undefined) {
      if (onCached) throw new AgentError('catalog-unavailable', 'Session list unavailable');
      return decorate(cached ? (scopes?.get(scope)?.rows ?? []) : []);
    }
    if (!scopes) this.#catalogs.set(backendId, scopes = new Map());
    let entry = scopes.get(scope);
    if (!entry) scopes.set(scope, entry = { sequence: 0, committed: 0 });
    const current = () => this.#catalogs.get(backendId) === scopes;
    const query = async () => {
      const sequence = ++entry.sequence;
      if (this.#registry.policy(backendId).kind === 'acp' && typeof this.#vendor?.fileChannelTokens === 'function') {
        await this.#channelOp(channels =>
          channels.syncGatewayForBackend(backendId, target => this.#ensureGateway(target)));
      }
      const scope = cwd ? { cwd } : { allProjects: true };
      const query = backend.catalog.list(scope);
      const querying = query.catch(() => {}).finally(() => this.#querying.delete(querying));
      this.#querying.add(querying);
      const policy = this.#registry.policy(backendId);
      const listed = [...await query];
      if (backend.catalog.listArchived) {
        const archived = await backend.catalog.listArchived(scope);
        for (const [i,row] of listed.entries()) listed[i] = { ...row, archived:false };
        const currentIds = new Set(listed.map(row => row.id));
        listed.push(...archived.filter(row => !currentIds.has(row.id)).map(row => ({ ...row, archived: true })));
      }
      const summaries = listed.map(row => ({
        ...(row.archived !== undefined && { archived: row.archived }),
        id: row.id,
        title: policy.title?.(row) ?? row.title?.text ?? '',
        titleSource: row.title?.source,
        cwd: row.cwd,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        model: row.model,
      }));
      const rows = policy.summaries ? await policy.summaries(summaries) : summaries;
      if (!rows.length && entry.rows?.length && this.#detected.get(backendId)?.detection.status === 'degraded')
        return entry.rows;
      if (current() && sequence > entry.committed) {
        entry.rows = rows;
        entry.committed = sequence;
      }
      return rows;
    };
    if (!cached) return decorate(await query());
    const rows = entry.rows;
    let refresh = entry.refresh;
    if (!refresh) {
      refresh = { listeners: new Map() };
      entry.refresh = refresh;
      refresh.promise = query().then(result => {
        if (entry.refresh === refresh) entry.refresh = undefined;
        if (current()) for (const receive of refresh.listeners.values()) receive(decorate(entry.rows));
        return result;
      }).finally(() => {
        if (entry.refresh === refresh) entry.refresh = undefined;
        for (const stop of refresh.listeners.keys()) stop();
      });
      refresh.promise.catch(() => {});
    }
    if (onCached) {
      await refresh.promise;
      if (!current()) throw new AgentError('catalog-unavailable', 'Session list changed');
      return decorate(entry.rows);
    }
    if (rows === undefined) return decorate(await refresh.promise);
    if (onRefresh && !signal?.aborted) {
      const stop = () => {
        refresh.listeners.delete(stop);
        signal?.removeEventListener('abort', stop);
      };
      refresh.listeners.set(stop, onRefresh);
      signal?.addEventListener('abort', stop, { once: true });
    }
    return decorate(rows);
  }

  start(options) {
    const { backendId, target, mode, reload } = options;
    const resume = target.kind === 'resume';
    const key = resume ? backendId + '/' + target.sessionId : Symbol();
    const share = resume && !mode && !reload;
    const open = async (id, request) => {
      try { return await this.#start(request, id); }
      finally { this.#reservations.delete(id); }
    };
    if (!resume || this.#live.has(key)) return this.#serialize(backendId, key, () => open(key,options), share);
    return this.#serialize(backendId, key, async () => {
      await this.#library.ready();
      const live = [...this.#live.values()].find(item =>
        item.backendId === backendId && item.session.ref.sessionId === target.sessionId);
      const owner = live?.key ?? this.#library.resolve(backendId,target.sessionId);
      if (owner === key) return open(key, options);
      const sessionId = owner.slice(backendId.length + 1);
      return this.#serialize(backendId, owner, () => open(owner,{...options,target:{...target,sessionId}}), share);
    }, share);
  }

  async #start({ backendId, target, mode, reload, opening }, reservation) {
    this.#checkEnabled(backendId);
    if (this.#applyingNetwork) throw new AgentError('agent-busy', 'Applying Host network settings.');
    this.#available(backendId);
    const defaults = target.kind === 'create' ? (await this.state.preferences()).defaults[backendId] : null;
    const requestedKey = target.kind === 'resume' ? `${backendId}/${target.sessionId}` : undefined;
    let previousModel;
    if (reload) {
      const live = this.#require(requestedKey);
      if (!this.#registry.policy(backendId).channelEffortLevels || this.#channels?.resolveForBackend(backendId)?.channel.id !== reload.channelId)
        throw new AgentError('bad-request', 'The active channel changed. Check /channel before retrying');
      if (live.instanceId !== reload.instanceId || live.clients.size !== 1 || live.feed.readers.size ||
          !sessionResting(live)) {
        throw new AgentError('agent-busy', 'Retry /effort when this chat is idle and open in only one window');
      }
      mode = currentMode(live);
      previousModel = live.route?.current ?? live.session.capabilities.models?.current().model;
      await this.close(requestedKey);
    }
    if (this.#live.has(requestedKey)) {
      if (mode) await this.setMode(requestedKey, mode);
      return requestedKey;
    }
    await this.settings();
    await this.#library.ready();
    const record = requestedKey && this.#library.get(requestedKey);
    if (record?.nativeId) target = {kind:'resume', sessionId:record.nativeId, cwd:record.cwd ?? target.cwd};
    const backend = (await this.#backends()).backends.get(backendId);
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    if (target.additionalDirectories?.length && !backend.negotiatesDirectories)
      throw new AgentError('unsupported', 'This agent does not support additional directories');
    for (;;) {
      if (this.#closing.size > 0) {
        await Promise.all(this.#closing);
        continue;
      }
      if (this.#live.size + this.#reservations.size < this.#maxLive) break;
      const victim = [...this.#live.values()].filter(live => this.#idle(live)).sort((a, b) => a.lastActive - b.lastActive)[0];
      if (!victim) throw new AgentError('too-many-sessions', `at most ${this.#maxLive} agent sessions can run on this host at once`);
      await this.close(victim.key);
    }
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    this.#reservations.add(reservation);
    let viaGateway = false;
    if (typeof this.#vendor?.fileChannelTokens === 'function') {
      viaGateway = await this.#channelOp(channels =>
        channels.syncGatewayForBackend(backendId, target => this.#ensureGateway(target)));
    }
    const cwd = target.kind === 'create' ? target.cwd : target.cwd ?? process.cwd();
    const mcpKey = this.#mcpKeys.get(requestedKey) ?? randomUUID();
    let live;
    const approvals = new McpApprovals(event => {
      this.#trackPermissions(live, [event]);
      this.#updateAsks(live, [event]);
      this.#publish(live, [event]);
    });
    const own = await this.#mcpServers?.(cwd, mcpKey), lent = await this.#peerServer?.lend(this.mcpAccess, backendId,
      (request, signal) => !!live && this.#live.get(live.key) === live && approvals.request(request, signal));
    await this.#cliPaths.all().catch(() => {});
    const envSnapshot = await this.#cliEnv.resolve().catch(() => undefined);
    const channel = viaGateway && this.#channels.resolveForBackend(backendId)?.channel;
    const route = channel ? this.#gatewaySessions.create(backendId, channel, this.#gateway.endpointFor(backendId)) : undefined;
    const access = this.#registry.policy(backendId).fullAccess;
    const requested = modeId(access, mode ?? defaults?.mode);
    const targetMode = requested ?? (target.kind === 'create' && access ? full : undefined);
    const launch = async (next, snapshot, selected) => {
      const servers = lent ? [...own ?? [], ...lent.servers] : own;
      const host = this.#host(backendId, cwd, 'en', servers, { envSnapshot: snapshot, mode: selected });
      const open = () => backend.open(next, host);
      const session = await (route ? route.open(open) : open());
      return { session, processFull: access?.active?.(host.launchArgs ?? []) ?? false };
    };
    let session, processFull;
    try { ({ session, processFull } = await launch(target, envSnapshot, targetMode)); }
    catch (error) {
      route?.close();
      lent?.end();
      if (/\b(?:ENOENT|ENOTDIR)\b/.test(error.message) && cwd && !statSync(cwd, { throwIfNoEntry: false })?.isDirectory()) {
        throw new AgentError('workspace-not-found', 'Workspace no longer exists: ' + cwd +
          (target.kind === 'resume' ? '. Restore the folder to resume this conversation.' : ''));
      }
      throw error;
    }
    const key = record?.nativeId ? requestedKey : `${backendId}/${session.ref.sessionId}`;
    if (this.#live.has(key)) {
      route?.close();
      lent?.end();
      await this.#disposeSession(key, session);
      if (mode) await this.setMode(key, mode);
      return key;
    }
    const startedAt = Date.now();
    live = {
      created: target.kind === 'create',
      goalImages: this.#registry.policy(backendId).goalImages?.(envSnapshot?.env ?? this.#cliEnv.cachedEnv()),
      access, processFull,
      defaultMode: access && (async () => modeId(access, (await this.state.preferences()).defaults[backendId]?.mode) ?? full),
      mcpApprovals: approvals,
      reopen: async (next, selected) => {
        if (lent?.mcp?.granted) lent.mcp.update(await lent.mcp.granted());
        return launch(next, await this.#cliEnv.resolve().catch(() => undefined), selected);
      },
      route, key, backendId, label: backend.descriptor?.label ?? backendId, session, viaGateway, feed: this.node.feed(`s/${key}`, { maxEntries: MAX_LOG + 1 }), awaited: 0, attaching: 0, retained: new Map(), settled: new Map(), lent, images: new Map(), submissions: new Map(), clients: new Set(), lastActive: startedAt, startedAt,
      staged: new StagedImages(), inputImages: new Map(), cost: new SessionCost(), asks: new Asks(() => this.hive?.look()),
      instructionFiles: new Map(),
      queue: [],
      model: null, title: null,
      pendingPermissions: new Map(),
      activity: new SessionActivity(),
      instanceId: randomUUID(), turnToken: 0, activeTurn: null, openTurns: new Map(), cancellation: undefined,
      tellsContext: false, contextReads: 0,
    };
    live.titles = new SessionTitle(live, this.#library,
      error => this.#logger?.warn?.('Could not save session title: ' + error.code));
    live.commands = new CommandRegistry(live, this.#registry.policy(backendId), event => {
      if (this.#live.get(key) === live) this.#publish(live, [event]);
    }, this.#library, input => {
      if (this.#require(key) !== live) throw new AgentError('review-stale', 'Reopen review in the current session.');
      if (live.activeTurn || live.session.status !== 'idle' || live.queue.length)
        throw new AgentError('review-busy', 'Wait for the current turn to finish before sending feedback.');
      return this.submit(key, input);
    }, this.#registry.extensions);
    let buffered = [];
    let history;
    try {
      let append = batch => batch, older = batch => batch;
      live.unsubscribe = session.subscribe(batch => (buffered ? buffered.push(batch) : this.#receive(live, append(batch))));
      let seed = await session.history();
      if (requested || (targetMode && sessionModes(live)?.options.some(o => o.id === targetMode))) {
        await applyMode(live, targetMode);
      }
      if (target.kind === 'resume') {
        const replay = await this.#registry.history(backendId, session.ref.sessionId, seed, session.capabilities.native);
        seed = replay.events;
        if (replay.older) older = replay.older;
        if (replay.append) {
          append = replay.append;
          buffered = buffered.map(append);
        }
      }
      const transcript = session.capabilities?.transcript;
      if (transcript?.older) {
        live.historyPages = () => transcript.hasOlder?.() ? new HistoryPages(transcript, async batch => {
          const normalized = this.#registry.normalize(backendId, await older(batch));
          return this.#library.project(key, normalized, { history: true, first: false })
            .map(event => this.#relay(live, event));
        }, live.instanceId) : undefined;
        live.older = live.historyPages();
      }
      history = this.#library.project(key, this.#registry.normalize(backendId, seed), { history: true });
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    } catch (error) {
      live.unsubscribe?.();
      route?.close();
      lent?.end();
      this.node.feeds.delete(`s/${key}`);
      await this.#disposeSession(key, session);
      throw error;
    }
    const watermark = history.reduce((max, event) => (event.seq === undefined ? max : Math.max(max, event.seq)), -Infinity);
    this.#updateTurns(live, history);
    this.#updateMetadata(live, history, true);
    this.#trackPermissions(live, history);
    live.cost.accept(history);
    for (const event of this.#withContext(live, history)) this.#log(live, this.#relay(live, live.commands.update(event)));
    this.#tellState(live, { instanceId: live.instanceId, activeTurn: live.activeTurn, cost: live.cost.snapshot() });
    live.feed.onLeft = () => { live.awaited = 0; live.lastActive = Date.now(); if (!this.#idleMs || this.#live.size > this.#maxLive) this.#reap(); };
    if (opening) this.#follow(live);
    this.#reservations.delete(reservation);
    this.#live.set(key, live);
    this.#closedLogs.delete(key); this.#changed(live.backendId, true, false);
    this.#mcpKeys.set(key, mcpKey);
    for (const batch of buffered) {
      const fresh = batch.filter(event => event.seq === undefined || event.seq > watermark);
      if (fresh.length) this.#receive(live, fresh);
    }
    buffered = null;
    this.#readContext(live);
    if (previousModel && (await this.capabilities(key)).models?.current !== previousModel) {
      await this.setModel(key, previousModel);
    }
    if (defaults?.model || defaults?.effort) {
      try {
        const { models } = await this.capabilities(key);
        if (defaults.model && models?.current !== defaults.model && models?.options.some(m => m.id === defaults.model))
          await this.setModel(key, defaults.model);
        const effort = session.capabilities.effort;
        if (defaults.effort && effort && effort.current() !== defaults.effort && effort.levels().some(e => e.id === defaults.effort))
          await this.setEffort(key, defaults.effort);
      } catch (error) {
        await this.close(key);
        throw error;
      }
    }
    if (!this.#idleMs || this.#live.size > this.#maxLive) this.#reap();
    return key;
  }

  attach(key, listener) {
    const live = this.#require(key);
    live.awaited = 0;
    live.clients.add(listener);
    live.lastActive = Date.now();
    return {
      key, events: logOf(live), submissions: [...live.submissions.values()].map(entry => entry.receipt),
      ...this.#describe(live), detach: () => {
        live.clients.delete(listener);
        live.lastActive = Date.now();
        if (!this.#idleMs || this.#live.size > this.#maxLive) this.#reap();
      },
    };
  }

  #follow(live) {
    live.awaited = Date.now() + FOLLOW_GRACE_MS;
    if (!this.#idleMs || this.#live.size > this.#maxLive)
      setTimeout(() => this.#reap(), FOLLOW_GRACE_MS + 1).unref?.();
  }

  async #discover(live, deferCatalog) {
    live.attaching++;
    try {
      const caps = await this.capabilities(live.key, deferCatalog);
      if (this.#live.get(live.key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
      return caps;
    } finally { live.attaching--; }
  }

  async olderHistory(key, instanceId, cursor) {
    const live = this.#require(key);
    if (live.instanceId !== instanceId) throw new AgentError('not-live', 'Session has changed');
    const { older } = live;
    const page = older ? await older.read(cursor) : { events: [] };
    if (live.older !== older || this.#live.get(key) !== live) throw new AgentError('not-live', 'Session has changed');
    return page;
  }

  toolDetail(key, instanceId, callId) {
    const live = this.#require(key);
    const events = [];
    if (live.instanceId === instanceId) {
      for (const [, event] of live.feed.entries.values()) {
        if (event.callId === callId && !event.parentCallId &&
            (event.type === 'tool.call' || event.type === 'tool.result')) events.push(event);
      }
    }
    if (events.length !== 2 || events[0].type !== 'tool.call' || events[1].type !== 'tool.result') {
      if (!events.length && live.instanceId === instanceId && live.older) return live.older.detail(callId);
      throw new AgentError('tool-detail-unavailable', 'Tool detail is no longer available');
    }
    return { events };
  }

  async view(key, deferCatalog) {
    const live = this.#require(key), capabilities = await this.#discover(live, deferCatalog);
    this.#follow(live);
    return { key, feed: `${this.node.id}/s/${key}`, submissions: [...live.submissions.values()].map(entry => entry.receipt), ...this.#describe(live), capabilities };
  }

  async prepareAttachment(key, snapshot = false, deferCatalog = false) {
    const live = this.#require(key);
    const capabilities = await this.#discover(live, deferCatalog);
    return listener => {
      if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
      const attachment = this.attach(key, listener);
      if (snapshot && !this.#idleMs) this.#follow(live);
      return { ...attachment, capabilities };
    };
  }

  async capabilities(key, deferCatalog = false) {
    const live = this.#require(key), { capabilities } = live.session;
    const policy = this.#registry.policy(live.backendId);
    const pending = deferCatalog && ((!live.route && capabilities.models) || capabilities.commands);
    const [modelOptions, commands] = pending ? [[], []] : await Promise.all([
      live.route || !capabilities.models ? [] : capabilities.models.list().catch(() => []),
      live.commands.discover().catch(() => live.commands.list()),
    ]);
    const modes = sessionModes(live);
    const delivery = this.#registry.delivery(live.backendId, capabilities);
    const model = live.route ? undefined : capabilities.models?.current();
    return {
      ...(live.older && { olderHistory: true }),
      ...(pending && { catalogPending: true }),
      ...Object.fromEntries(FLAGS.map(name => [name, capabilities[name] !== undefined])),
      ...Object.fromEntries(Object.entries(METHODS).map(([flag, [name, method]]) => [flag, typeof capabilities[name]?.[method] === 'function'])),
      ...(capabilities.goals && {
        goalActions: Object.keys(capabilities.goals).filter(k => typeof capabilities.goals[k] === 'function'),
        goalBudget: !!capabilities.goals.tokenBudget,
      }),
      queues: true, queueOwner: policy.queueInHub || live.session.queueInHub ? 'host' : policy.queueOwner ?? 'harness',
      steer: !!delivery.direct,
      steerImages: delivery.images,
      instructionFile: policy.instructionFile ?? 'AGENTS.md',
      modeCommand: policy.modeCommand, usage: !!policy.usage && !live.route,
      images: capabilities.images ? imageLimits(capabilities.images.limits) : null,
      actions: this.#sessionActions(live.backendId, live.session.ref.sessionId, capabilities).actions,
      audio: !!capabilities.audio, embeddedContext: !!capabilities.embeddedContext,
      additionalDirectories: !!capabilities.additionalDirectories,
      models: live.route ? { current: live.route.current, options: live.route.options } : capabilities.models === undefined ? null : {
        current: model.model,
        options: modelOptions,
      },
      modes,
      configuration: capabilities.configuration?.list(),
      inventorySections: capabilities.inventorySections,
      effort: capabilities.effort === undefined ? null : {
        current: capabilities.effort.current() ?? null,
        levels: capabilities.effort.levels().map(levelOf),
        ...optional('defaultEffort', model ? capabilities.effort.forModel?.(model)?.defaultEffort : undefined),
      },
      ...this.#usage(live),
      commands,
      auth: capabilities.auth === undefined ? null : { login: typeof capabilities.auth.login === 'function' },
    };
  }

  sandboxFiles(key) {
    return (this.#live.get(key) ?? this.#closedLogs.get(key))?.sandbox?.files;
  }

  async workspaceRoot(key) {
    const known = this.#live.get(key)?.session.cwd ?? this.#closedLogs.get(key)?.cwd;
    if (known) return known;
    const slash = key.indexOf('/');
    if (slash < 1) throw new AgentError('bad-request', 'invalid workspace key');
    const backend = key.slice(0, slash), id = key.slice(slash + 1);
    const find = rows => rows?.find(row => row.id === id)?.cwd;
    const cached = find(this.#catalogs.get(backend)?.get(null)?.rows);
    return cached ?? find(await this.sessions(backend));
  }

  get busy() {
    return !!(this.#applyingNetwork || this.#operations.size || this.#installing.size || this.#closing.size ||
      [...this.#live.values()].some(live => !sessionResting(live)));
  }

  get canRestart() {
    if (this.busy) return false;
    for (const live of this.#live.values()) {
      if (live.attaching || live.clients.size || live.feed.readers.size || Date.now() < live.awaited) return false;
    }
    return true;
  }

  liveSessions() {
    return [...this.#live.values()]
      .sort((a, b) => b.lastActive - a.lastActive)
      .map(live => ({ key: live.key, ...this.#describe(live),
        lastActive: live.lastActive, clients: live.clients.size + live.feed.readers.size, startedAt: live.startedAt }));
  }

  async settings(update) {
    const settings = await this.#settings.update(update);
    this.#idleMs = settings.idleMinutes * 60_000;
    this.#maxLive = settings.maxLive;
    this.#settingsSynced = true;
    if (update?.idleMinutes !== undefined || update?.maxLive !== undefined) this.#reap();
    if (update && Object.values(update).some(v => v !== undefined)) this.#changed();
    return { ...settings, phone: this.#phone };
  }

  async submit(key, input, placement = 'turn') {
    const live = this.#require(key);
    if (live.sessionReload) throw new AgentError('agent-busy', 'Wait for the session to reload.');
    live.lastActive = Date.now();
    const fingerprint = createHash('sha256').update(JSON.stringify([placement, input.text, input.images, input.attachments, input.blocks])).digest('hex');
    const previous = live.submissions.get(input.clientMessageId);
    if (previous) {
      if (previous.fingerprint !== fingerprint) throw new AgentError('input-id-conflict', 'clientMessageId already belongs to a different input');
      return previous.promise;
    }
    if (this.#applyingNetwork) throw new AgentError('agent-busy', 'Applying Host network settings.');
    this.#available(live.backendId);
    if (input.attachments !== undefined) {
      if (!Array.isArray(input.attachments) || !input.attachments.length || input.text.trimStart().startsWith('/'))
        throw new AgentError('bad-request', 'Attach files to a regular prompt');
      for (const file of input.attachments) {
        if (!file || !['audio','file'].includes(file.kind) || typeof file.name !== 'string' || !file.name ||
            typeof file.mediaType !== 'string' || (file.kind === 'audio' && !file.mediaType.startsWith('audio/')) ||
            typeof file.base64 !== 'string' || Buffer.from(file.base64, 'base64').toString('base64') !== file.base64)
          throw new AgentError('bad-request', 'Invalid attachment');
        if (!(file.kind === 'audio' ? live.session.capabilities.audio : live.session.capabilities.embeddedContext))
          throw new AgentError('unsupported', 'Agent does not accept this attachment');
      }
    }
    if (input.images?.length && !live.session.capabilities.images) throw new AgentError('unsupported', 'Agent does not accept images');
    const images = input.images === undefined ? [] : decodeImages(input.images, live.session.capabilities.images?.limits);
    const entry = { fingerprint, placement };
    const record = (state, detail = {}) => {
      entry.receipt = { type: 'input.delivery', clientMessageId: input.clientMessageId, placement: entry.placement, state, time: Date.now(), ...detail };
      this.#publish(live, [entry.receipt]);
    };
    entry.promise = Promise.resolve().then(() => this.#deliver(live, input, images, entry)).then(result => {
      record(result.accepted ? 'accepted' : 'refused', { result });
      return result;
    }, error => {
      const failure = new AgentError('submission-unknown', String(error?.message ?? error));
      record('unknown', { error: { code: failure.code, message: failure.message } });
      throw failure;
    });
    live.submissions.set(input.clientMessageId, entry);
    record('received');
    return entry.promise;
  }

  async #deliver(live, input, images, entry) {
    let { placement } = entry;
    const refuse = async (reason, staged) => {
      await staged?.release();
      return { accepted: false, dropped: true, reason };
    };
    let staged;
    try {
      await this.#network?.ready();
      if (input.text.trimStart().startsWith('/')) {
        input = { ...input };
        const command = await live.commands.dispatch(input, images);
        if (command) return command;
      }
      if (images.length > 0) staged = await live.staged.stage(images);
    } catch (error) {
      return refuse(String(error?.message ?? error));
    }
    if (this.#live.get(live.key) !== live) return refuse('this session is no longer running on the host', staged);
    if (live.cancellation) return refuse('a cancellation is still unsettled for this session', staged);
    const policy = this.#registry.policy(live.backendId);
    const delivery = this.#registry.delivery(live.backendId, live.session.capabilities);
    const canSteer = staged ? delivery.images : delivery.direct;
    if (input.nativeCommand && placement === 'steer') placement = entry.placement = 'followup';
    if (placement === 'steer' && !canSteer) {
      placement = 'followup';
      entry.placement = placement;
    }
    if (placement === 'followup' && (policy.queueInHub || live.session.queueInHub)) {
      if (live.queue.length > 0 || live.session.status !== 'idle') {
        if (live.queue.length >= MAX_QUEUED) return refuse('too many messages are already waiting for this turn', staged);
        live.queue.push({ input, staged, sent: false });
        this.#publish(live, [this.#pending(live)]);
        return { accepted: true };
      }
      placement = 'followup';
    }
    return this.#send(live, input, staged, placement);
  }

  async #send(live, input, staged, placement) {
    if (input.nativeCommand && !live.commands.accepts(input.nativeCommand)) {
      await staged?.release();
      return { accepted: false, dropped: true, code: 'command-disabled', reason: 'This command is no longer available.' };
    }
    let layout;
    if (staged) {
      const marks = input.images.map(image => image.mark);
      const marked = marks.every(m => Array.isArray(m) && m.length === 2 &&
        Number.isSafeInteger(m[0]) && m[0] >= 0 && Number.isSafeInteger(m[1]) && m[1] > 0);
      layout = { marks: marked ? marks : staged.refs.map((_, i) => [Buffer.byteLength(input.text), i + 1]) };
      live.inputImages.set(input.clientMessageId, { refs: staged.refs, layout });
    }
    const result = await live.session.submit({ text: input.text, clientMessageId: input.clientMessageId,
      ...(input.blocks && { blocks: input.blocks }), ...(staged && { images: staged.refs }), ...(input.attachments && { attachments: input.attachments }) }, placement);
    const binding = live.rebound;
    if ((binding || layout) && result.accepted !== false) {
      await this.#library.update(live.key, row => ({
        ...row,
        ...(binding && { nativeId: live.session.ref.sessionId, updatedAt: Date.now() }),
        ...(layout && { layouts: { ...row.layouts, [input.clientMessageId]: layout } }),
      }));
      live.rebound = false;
    }
    if (result.accepted === false && result.dropped !== true) {
      throw new Error(result.reason ?? 'the backend did not confirm input delivery');
    }
    if (staged && result.accepted === false) {
      live.inputImages.delete(input.clientMessageId);
      await staged.release();
    }
    return result;
  }

  #pending(live, change = {}) {
    return { type: 'pending.changed', items: live.queue.map(({ input }) => ({ id: input.clientMessageId, text: input.text, placement: 'followup' })), ...change };
  }

  #drain(live) {
    const next = live.queue[0];
    if (next === undefined || next.sent || live.cancellation || live.session.status !== 'idle' || this.#live.get(live.key) !== live) return;
    next.sent = true;
    const id = next.input.clientMessageId;
    const leave = change => {
      const index = live.queue.indexOf(next);
      if (index === -1) return;
      live.queue.splice(index, 1);
      this.#publish(live, [this.#pending(live, change)]);
    };
    this.#send(live, next.input, next.staged, 'turn').then(
      result => {
        if (!result.accepted) {
          leave({ dropped: [id] });
        }
      },
      error => {
        leave({ discarded: [id] });
        this.notifications?.events.blocked(live);
      },
    ).finally(() => this.#drain(live));
  }

  #discardQueue(live) {
    const discarded = live.queue.filter(item => !item.sent);
    if (discarded.length === 0) return;
    live.queue = live.queue.filter(item => item.sent);
    for (const { staged } of discarded) staged?.release().catch(() => {});
    const ids = discarded.map(({ input }) => input.clientMessageId);
    this.#publish(live, [this.#pending(live, { discarded: ids })]);
  }

  handoff(key) {
    const live = this.#require(key);
    return createHandoff(logOf(live), { key, backendId: live.backendId, sessionId: live.key.slice(live.backendId.length + 1) });
  }

  submission(key, clientMessageId) {
    return this.#require(key).submissions.get(clientMessageId)?.receipt ?? null;
  }

  cancel(key, cause = 'user', target) {
    const live = this.#require(key);
    if (!target && (live.activeTurn || ['running', 'requires-action'].includes(live.session.status))) {
      throw new AgentError('cancel-target-required', 'cancel needs the instanceId and turnToken of the turn it stops');
    }
    const current = this.#targets(live, target);
    if (current && live.cancellation) {
      const previous = live.cancellation;
      if (previous.target.turnToken !== target.turnToken) throw new AgentError('cancel-pending', 'a previous cancellation is still unsettled');
      if (previous.cause !== cause) throw new AgentError('cancel-conflict', 'this turn is already being cancelled with another cause');
      return previous.promise;
    }
    const record = {
      cancelId: randomUUID(), target: target ?? null, cause, ended: false,
      turn: current ? live.activeTurn.turn : undefined,
      turnState: current ? live.openTurns.get(live.activeTurn.turn) : undefined,
    };
    const request = { type: 'turn.cancel.request', cancelId: record.cancelId, target: record.target, cause, turn: record.turn, time: Date.now() };
    if (!current) {
      this.#publish(live, [request]);
      return Promise.resolve(this.#finishCancel(live, record, { outcome: 'skipped', reason: 'target-no-longer-active' }));
    }
    record.promise = Promise.resolve().then(async () => {
      if (!this.#targets(live, record.target)) return this.#finishCancel(live, record, { outcome: 'skipped', reason: 'target-no-longer-active' });
      const unknown = { outcome: 'unknown', error: { code: 'cancel-result-unknown', message: 'the backend did not return a cancellation receipt' } };
      const deadline = new Promise(resolve => {
        record.timer = setTimeout(() => {
          if (this.#targets(live, record.target) && live.cancellation === record) {
            this.#discardQueue(live);
            this.#receive(live, [{ type: 'turn.end', turn: record.turn, reason: { kind: 'interrupted' }, time: Date.now() }]);
            void this.close(key);
          }
          resolve(unknown);
        }, 6000);
        record.timer.unref?.();
      });
      const stop = live.session.cancel(cause).catch(() => unknown);
      for (const [id, kind] of live.asks.pending()) {
        if (!this.#targets(live, record.target)) break;
        try {
          if (kind === 'question') this.answerQuestion(key, id, null);
          else this.respondPermission(key, id, { kind: 'reject' });
        } catch (error) {
          this.#debug('cancel: ' + cleanAgentDiagnostic(error.message));
        }
      }
      const receipt = await Promise.race([stop, deadline]);
      const waiting = live.queue.filter(item => !item.sent).map(({ input }) => input.clientMessageId);
      return this.#finishCancel(live, record, waiting.length === 0 ? receipt : { ...receipt, stillQueued: [...(receipt.stillQueued ?? []), ...waiting] });
    });
    live.cancellation = record;
    live.stoppedTurn = record.turn;
    if (cause === 'interrupt') this.#discardQueue(live);
    this.#publish(live, [request]);
    return record.promise;
  }

  respondPermission(key, requestId, decision) {
    const live = this.#require(key);
    if (live.settled.has(requestId)) return { already: live.settled.get(requestId) };
    if (live.mcpApprovals.respond(requestId, decision)) return {};
    const permissions = this.#capability(key, 'permissions', 'has no permission prompts');
    const request = live.pendingPermissions.get(requestId);
    if (decision.optionId && request && !request.options?.some(o => o.id === decision.optionId && o.kind === decision.kind))
      throw new AgentError('bad-request', 'The selected permission option was not offered');
    permissions.respond(requestId, decision);
    live.pendingPermissions.delete(requestId);
    return {};
  }

  answerQuestion(key, requestId, answers) {
    const questions = this.#capability(key, 'questions', 'has no questions');
    if (answers === null) questions.cancel(requestId);
    else questions.respond(requestId, answers);
  }

  pendingAsks(key) { return this.#live.get(key)?.asks.list() ?? []; }

  async answerAsk(key, askId, answer) {
    const live = this.#live.get(key);
    if (!live) return { already: true };
    const taken = live.asks.answer(askId, answer);
    if (!taken) return { already: true };
    if (taken.option) {
      const { kind, id } = taken.option;
      this.respondPermission(key, taken.id, { kind, optionId: id, ...(taken.text && { message: taken.text }) });
    } else if (taken.answers) this.answerQuestion(key, taken.id, { answers: taken.answers });
    return {};
  }

  async setModel(key, model) {
    const live = this.#require(key);
    if (live.route) {
      if (!live.route.options.some(option => option.id === model)) throw new AgentError('unknown-model', 'Model not available on this channel');
      live.route.current = model;
      this.#receive(live, [{ type: 'model.changed', model, time: Date.now() }]);
      return { kind: 'switched' };
    }
    return this.#capability(key, 'models', 'cannot switch models').set({ model });
  }

  async setMode(key, mode) {
    const live = this.#require(key);
    if (live.sessionReload) throw new AgentError('agent-busy', 'Wait for the session to reload.');
    mode = modeId(live.access, mode);
    const option = sessionModes(live)?.options.find(o => o.id === mode);
    if (!option) throw new AgentError('unsupported', 'Mode not offered by this agent');
    if (option.reload) {
      this.#available(live.backendId);
      await reloadSession(live, this.#recovery(), mode);
    } else {
      await applyMode(live, mode);
    }
    if (this.#live.get(key) !== live) throw new AgentError('not-live', 'This session is no longer running');
    this.hive?.look();
    return { mode: currentMode(live) };
  }

  #usage(live) {
    return {
      ...optional('weekly', live.weekly?.resetsAt <= Date.now() ? undefined : live.weekly),
      ...optional('contextUsage', live.contextUsage),
    };
  }

  #refreshUsage(live) {
    if (live.refreshing || (!live.session.capabilities.refreshLimits && !this.#registry.policy(live.backendId).usage)) return;
    live.refreshing = this.usage(live.key).catch(() => {}).finally(() => { live.refreshing = null; });
  }

  async inspectAgent(id, read) {
    this.#checkEnabled(id);
    const backend = (await this.#backends()).backends.get(id);
    if (!backend.catalog) await this.list({ only: [id] });
    if (!backend.catalog?.inspect) throw new AgentError('unsupported', 'Agent inspection unavailable');
    return backend.catalog.inspect(read);
  }

  async backendUsage(id, detail) {
    await this.#backends();
    const { usage } = this.#registry.policy(id);
    if (!this.#registry.backends.has(id) || !usage) throw new AgentError('unsupported', 'Open a session to view usage');
    return { allowances: (await usage(this, detail === 'full')).filter(b => !(b.resetsAt <= Date.now())) };
  }

  async usage(key, detail) {
    const live = this.#require(key);
    const { capabilities } = live.session;
    await capabilities.refreshLimits?.();
    const data = this.#usage(live);
    if (capabilities.context && detail === 'full') {
      try { data.contextUsage = await this.contextUsage(key, detail); }
      catch { data.contextError = 'usage-unavailable'; }
    }
    const { usage } = this.#registry.policy(live.backendId);
    if (usage && !live.route) {
      const buckets = await usage(this, detail === 'full').catch(() => { data.allowancesError = 'usage-unavailable'; return []; });
      data.allowances = buckets.filter(b => !(b.resetsAt <= Date.now()));
      const weekly = data.allowances.find(b => b.window === 'weekly');
      if (weekly) {
        data.weekly = weekly;
        if (weekly.left !== live.weekly?.left || weekly.resetsAt !== live.weekly?.resetsAt) {
          this.#publish(live, [{ type: 'rate-limit', info: { windows: [
            { name: 'seven_day', utilization: (100 - weekly.left) / 100, resetsAt: weekly.resetsAt },
          ] } }]);
        }
      }
    }
    return data;
  }

  async setEffort(key, effort) {
    if (effort === '' && !this.#registry.policy(this.#require(key).backendId).emptyEffort)
      throw new AgentError('bad-request', 'effort must be a level id or null');
    return this.#capability(key, 'effort', 'has no effort levels').set(effort);
  }

  async compact(key) {
    await this.#capability(key, 'compact', 'cannot compact').run();
  }

  async init(key) {
    await this.#capability(key, 'init', 'cannot initialize project instructions').run();
  }

  async contextUsage(key, detail = 'summary') {
    return this.#capability(key, 'context', 'does not report context usage').usage(detail);
  }

  async configure(key, id, value) {
    const config = this.#capability(key, 'configuration', 'has no session options');
    await config.set(id, value);
    return { fields: config.list() };
  }

  async goal(key, action, objective, tokenBudget) {
    const goals = this.#capability(key, 'goals', 'has no goal');
    if (typeof goals[action] !== 'function') throw new AgentError('unsupported', 'Goal action unavailable');
    if (tokenBudget !== undefined && !goals.tokenBudget) throw new AgentError('unsupported', 'Goal budget unavailable');
    if (objective === undefined) await goals[action]();
    else await goals[action](objective, tokenBudget === undefined ? undefined : { tokenBudget });
  }

  async stopSubagent(key, agentId) {
    return this.#capability(key, 'subagents', 'has no subagents').interrupt(agentId);
  }

  async subagentHistory(key, agentId, window) {
    const live = this.#require(key);
    const page = await this.#method(key, 'subagents', 'history', 'cannot read a subagent transcript').history(agentId, window);
    return { ...page, events: page.events.map(event => this.#relay(live, event)) };
  }

  async reconnectMcp(key, server) {
    await this.#method(key, 'mcp', 'reconnect', 'cannot reconnect MCP servers').reconnect(server);
  }

  async toggleMcp(key, server, enabled) {
    await this.#method(key, 'mcp', 'toggle', 'cannot turn MCP servers on or off').toggle(server, enabled);
  }

  async rename(key, title) {
    this.#capability(key, 'rename', 'cannot be renamed');
    const live = this.#require(key);
    await this.organize(live.backendId, key.slice(live.backendId.length + 1), { action: 'rename', value: title });
  }

  async stopTask(key, taskId) {
    return this.#capability(key, 'tasks', 'has no background tasks').stop(taskId);
  }

  async taskOutput(key, taskId) {
    return (await this.#capability(key, 'tasks', 'has no background tasks').readOutput?.(taskId)) ?? null;
  }

  async account(key) {
    return this.#capability(key, 'account', 'does not report its account').info();
  }

  panel(key, message) {
    const live = this.#require(key);
    live.lastActive = Date.now();
    return live.commands.panel(message);
  }

  review(key, message) {
    const live = this.#require(key);
    live.lastActive = Date.now();
    return live.commands.review(message);
  }

  async commands(key) {
    return this.#require(key).commands.discover(true);
  }

  async inventory(key) {
    const live = this.#require(key);
    const result = await this.#vendor.inventory(live.session);
    if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
    live.instructionFiles = new Map((result.instructionFiles ?? []).map(file => [file.path, file.scope]));
    const sections = live.session.capabilities.inventorySections;
    return sections ? { ...result, sections } : result;
  }

  instructionFile(key, path) {
    this.#listedInstruction(key, path);
    return { path, text: readInstructionFile(path) };
  }

  saveInstructionFile(key, path, text) {
    const { live, scope } = this.#listedInstruction(key, path);
    writeInstructionFile(path, text, { cwd: live.session.cwd, scope, allowedPaths: [...live.instructionFiles.keys()] });
    return { path };
  }

  putFile(key, chunk) {
    const live = this.#require(key);
    return (live.uploads ??= new FileUploads(live.session.cwd)).put(chunk);
  }

  #listedInstruction(key, path) {
    const live = this.#require(key);
    if (!live.instructionFiles.has(path)) throw new AgentError('bad-request', 'path is not listed by this session inventory');
    return { live, scope: live.instructionFiles.get(path) };
  }

  async auth(key, action) {
    const auth = this.#capability(key, 'auth', 'reports no sign-in state');
    const login = typeof auth.login === 'function';
    const onHost = !login && this.#registry.policy(this.#require(key).backendId).hostLogin;
    if (action === 'status') return { ...await auth.status(), login, ...(onHost ? { command: onHost } : {}) };
    if (onHost) throw new AgentError('login-required', `run ${onHost} on the host, then close and resume this session`);
    if (!login) throw new AgentError('unsupported', 'this session has no login flow');
    const id = this.#require(key).backendId;
    await this.#reserve({ id }, this.#vendor, {
      kind: 'login', listeners: new Set(),
      authenticate: async () => { await auth.login(); return true; },
    });
    return {};
  }

  async authBackend(backend, action, loginId, force = false, code = undefined, provider = undefined, type = undefined) {
    this.#checkEnabled(backend);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (this.#registry.needsDiscovery(backend)) {
      await this.#backends();
      if (!this.#registry.backends.has(backend)) throw new AgentError('unsupported', 'Unknown agent');
    }
    const { authenticate } = this.#registry.policy(backend);
    const request = () => authenticate
      ? authenticate({ action, loginId, force, code, provider, type, signal: this.#stopInstall.signal })
      : this.#login.auth(backend, action, loginId, force, code, provider, type);
    if (action === 'logout') {
      const mode = this.#registry.policy(backend).logout;
      if (!mode || loginId !== undefined) throw new AgentError('unsupported', 'This agent does not support this sign-out request.');
      if (mode === 'account' && provider !== undefined) throw new AgentError('bad-request', 'This login has no provider selection.');
    }
    if (loginId === undefined && (action === 'login' || action === 'logout')) {
      const first = Promise.withResolvers();
      const job = { kind: 'login', logout: action === 'logout', listeners: new Set(), authenticate: async () => {
        const state = await request();
        if (job.logout || authenticate) {
          job.result = state;
          return true;
        }
        job.loginId = state.loginId;
        if (this.#login.signingIn(backend)) {
          first.resolve(state);
          this.notifications?.events.signIn(backend, job);
        }
        await this.#login.finished(backend);
        job.cancelled = this.#login.cancelled(backend);
        job.failed = !this.#login.changed(backend);
        job.result = state;
        return this.#login.changed(backend);
      } };
      const done = this.#reserve({ id: backend }, this.#vendor, job);
      done.then(() => first.resolve(job.result), error => {
        if (job.result?.loginId) this.#login.failSync(backend, error);
        first.reject(error);
      });
      return first.promise;
    }
    const job = this.#installing.get(backend);
    if (job && job.kind !== 'login') this.#available(backend);
    const result = await request();
    if (loginId && job?.loginId === loginId && !this.#login.signingIn(backend)) await job.promise;
    if (this.#registry.policy(backend).cacheLogin && action === 'status' && loginId === undefined
      && (result?.auth === 'ok' || result?.auth === 'missing')) {
      this.#cachedLogin.set(backend, result.auth);
    }
    return result;
  }

  async releaseIdle(key, instanceId, ifUnused = false) {
    if (ifUnused && !this.#live.has(key)) return;
    const live = this.#require(key);
    if (ifUnused && (live.instanceId !== instanceId || live.clients.size || live.feed.readers.size || live.attaching || live.submissions.size)) return;
    if (live.instanceId !== instanceId)
      throw new AgentError('not-live', 'This session has been reopened. Select it again.');
    this.#available(live.backendId);
    requireResting([live]);
    await this.close(key);
  }

  async close(key) {
    const live = this.#live.get(key);
    if (live === undefined) return;
    this.#live.delete(key);
    this.#prunePinnedGatewayRoute(live.backendId);
    live.unsubscribe?.();
    const closing = this.#retire(live, true);
    this.#end(live, 'closed');
    await closing;
  }

  async closeAll(backendId) {
    const lives = [...this.#live.values()]
      .filter(live => backendId === undefined || live.backendId === backendId);
    await Promise.all(lives.map(async live => {
      await this.close(live.key);
      await live.closing;
    }));
    return { closed: lives.length };
  }

  async dispose() {
    this.#disposed = true;
    this.#listeners.clear();
    this.state.dispose();
    await this.state.pending;
    this.catalogs.dispose();
    this.#pinnedGatewayRoutes.clear();
    this.#detectPending.clear();
    for (const entry of this.#detected.values()) clearTimeout(entry.retry);
    this.#catalogs.clear();
    clearInterval(this.#reaper);
    clearInterval(this.#usageTimer);
    this.hive?.dispose();
    this.#stopInstall.abort();
    await Promise.all([this.#drainOperations(), this.#channelOps, this.#settings.pending, this.#cliPaths.pending, this.#launchArgs.pending, ...this.#detecting, ...this.#querying, ...[...this.#installing.values()].map(job => job.promise.catch(() => {})), this.#login.dispose(), ...[...this.#live.keys()].map(key => this.close(key))]);
    await Promise.all(this.#closing);
    await this.#library.pending;
    await this.#gateway?.close().catch(() => {});

    await this.#peerServer?.close();
    await this.mcpAccess?.close();
    for (const uploads of this.#uncleanedUploads) this.#disposeUploads(uploads);
    await Promise.all([...this.#uncleaned].map(staged => staged.dispose()));
    await this.#module?.catch(() => undefined);
    await this.#registry.dispose();
    this.#network?.dispose();
  }

  #sessionDeletion(backendId) {
    const policy = this.#registry.policy(backendId);
    if (!policy.sessionDeletion) return null;
    const file = this.#detected.get(backendId)?.detection.executablePath ??
      this.#locateForBackend(backendId, this.#vendor)?.executablePath;
    if (!file) return null;
    const { launchArgs = [] } = launchOptions(backendId, this.#launchArgs.getSync(backendId), policy);
    return policy.sessionDeletion(file, launchArgs, this.#cliEnv.cachedEnv()) ?? null;
  }

  #sessionActions(backendId, native, caps, deletion) {
    const actions = sessionActions(this.#registry.backends.get(backendId), caps);
    if (!actions.includes('delete')) {
      if (deletion === undefined) deletion = this.#sessionDeletion(backendId);
      if (deletion?.accepts(native) && !(caps && deletion.offlineOnly)) actions.push('delete');
    }
    const { renameInCli } = this.#registry.policy(backendId);
    if (!actions.includes('rename') && renameInCli) {
      const { executable, args, command } = renameInCli(native);
      const cli = this.#detected.get(backendId)?.detection.executablePath || executable;
      const quote = word => /^[a-zA-Z0-9./_-]+$/.test(word) ? word : "'" + word.replaceAll("'", "'\\''") + "'";
      return { actions, renameInCli: { resume: [cli, ...args].map(quote).join(' '), command } };
    }
    return { actions };
  }

  #describe(live) {
    return {
      backendId: live.backendId,
      sessionId: live.key.slice(live.backendId.length + 1),
      ...this.#sessionActions(live.backendId, live.session.ref.sessionId, live.session.capabilities),
      instanceId: live.instanceId,
      activeTurn: live.activeTurn,
      activity: live.activity.current,
      cost: live.cost.snapshot(),
      cwd: live.session.cwd,
      status: live.session.status === 'disposed' && this.#installing.has(live.backendId) ? 'idle' : live.session.status,
      model: live.model,
      title: live.title,
    };
  }

  #receive(live, batch) {
    if (this.#live.get(live.key) !== live) return;
    batch = this.#registry.normalize(live.backendId, batch);
    const reset = batch.findLastIndex(e => e.type === 'session.reset' && !e.parentCallId);
    if (reset >= 0) {
      live.older = live.historyPages?.();
      live.contextUsage = undefined;
      live.tellsContext = false;
      batch[reset] = { ...batch[reset], historyInstance: live.older ? live.instanceId : null };
    }
    this.#trackPermissions(live, batch);
    const disposed = live.session.status === 'disposed' || batch.some(event => event.type === 'session.status' && event.status === 'disposed');
    if (disposed || batch.some(e => !e.parentCallId && (e.type === 'turn.end' || e.type === 'session.reset')))
      live.mcpApprovals.cancel();
    if (batch.length === 0 && !disposed) return;
    this.#updateTurns(live, batch);
    if (disposed) {
      live.cancellation = undefined;
      live.activeTurn = null;
      live.openTurns.clear();
    }
    this.#updateMetadata(live, batch);
    this.#updateAsks(live, batch);
    if (disposed) live.asks.clear();
    live.cost.accept(batch);
    const sent = live.queue[0]?.sent ? live.queue[0].input.clientMessageId : undefined;
    if (sent !== undefined && batch.some(event => event.type === 'user.message' && event.id === sent)) {
      live.queue.shift();
      batch = batch.flatMap(event => (event.type === 'user.message' && event.id === sent ? [this.#pending(live, { claimed: [sent] }), event] : [event]));
    }
    if (disposed && live.queue.length > 0) {
      const dropped = live.queue.map(({ input }) => input.clientMessageId);
      live.queue = [];
      batch = [...batch, this.#pending(live, { dropped })];
    }
    if (batch.length > 0) {
      if (batch.some(e => e.type === 'commands.changed')) batch = batch.map(e => live.commands.update(e));
      this.#publish(live, this.#withContext(live, batch));
      this.hive?.look();
      if (batch.some(event => CONTEXT_MOVES.has(event.type))) this.#readContext(live);
      if (!disposed && batch.some(e => e.type === 'turn.end' && !e.parentCallId)) this.#refreshUsage(live);
    }
    if (!disposed) {
      if (live.nextMcp) this.#refreshNativeMcp(live);
      return this.#drain(live);
    }
    if (this.#live.get(live.key) === live) {
      this.#live.delete(live.key);
      this.#prunePinnedGatewayRoute(live.backendId);
      void this.#retire(live, false);
      live.unsubscribe?.();
      this.#end(live, 'ended');
    }
  }

  #trackPermissions(live, events) {
    for (const event of events) {
      if (event.type === 'permission.request') {
        live.pendingPermissions.set(event.request.requestId, event.parentCallId
          ? { ...event.request, parentCallId: event.parentCallId } : event.request);
      } else if (event.type === 'permission.settled') {
        live.pendingPermissions.delete(event.requestId);
      } else if (event.type === 'session.reset' && !event.parentCallId) {
        live.pendingPermissions.clear();
      } else if (event.type === 'turn.end' && !event.parentCallId) {
        for (const [id, request] of live.pendingPermissions) if (!request.parentCallId) live.pendingPermissions.delete(id);
      }
    }
  }

  #withContext(live, batch) {
    return batch.flatMap(event => {
      if (!event.parentCallId && event.type === 'context.usage') live.tellsContext = true;
      if (live.tellsContext || event.type !== 'assistant.message' || event.parentCallId !== undefined || !event.usage) return [event];
      const { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } = event.usage;
      const used = input + output + cacheRead + cacheWrite;
      if (used === 0) return [event];
      live.contextReads += 1;
      return [event, { type: 'context.usage', used }];
    });
  }

  #readContext(live) {
    const context = live.session.capabilities?.context;
    if (!context || live.tellsContext || live.session.status === 'disposed') return;
    const read = ++live.contextReads;
    Promise.resolve().then(() => context.usage('summary')).then(({ used, max }) => {
      if (live.tellsContext || !(max > 0)) return;
      this.#publish(live, [read === live.contextReads ? { type: 'context.usage', used, max } : { type: 'context.capacity', contextWindow: max }]);
    }).catch(error => this.#logger?.debug?.(`agents: context usage failed (${error?.message ?? error})`));
  }

  async #disposeSession(key, session) {
    try { await session.dispose(); }
    catch (error) {
      this.#logger?.warn?.(cleanAgentDiagnostic(`agents: ${key} session dispose failed (${error?.code ?? 'UNKNOWN'}: ${error?.message ?? error})`));
    }
  }

  #disposeUploads(uploads) {
    const failures = uploads.dispose();
    if (failures.length === 0) this.#uncleanedUploads.delete(uploads);
    else this.#uncleanedUploads.add(uploads);
    for (const { id, error } of failures) {
      this.#logger?.warn?.(`agents: upload cleanup failed (${id}.part: ${error.code})`);
    }
  }

  #retire(live, disposeBackend) {
    live.commands.close();
    const closing = (async () => {
      if (disposeBackend) await this.#disposeSession(live.key, live.session);
      await live.staged.dispose().catch(error => {
        this.#logger?.warn?.(`agents: image cleanup failed (${error?.code ?? error})`);
        this.#uncleaned.add(live.staged);
      });
      if (live.uploads) this.#disposeUploads(live.uploads);
    })().finally(() => this.#closing.delete(closing));
    live.closing = closing;
    this.#closing.add(closing);
    return closing;
  }

  #publish(live, batch) {
    if (this.#live.get(live.key) !== live) return;
    live.lastActive = Date.now();
    const events = batch.map(event => this.#relay(live, event));
    for (const event of events) this.#log(live, event);
    this.notifications?.events.receive(live, events);
    const message = { op: 'events', key: live.key, activity: live.activity.current, instanceId: live.instanceId, activeTurn: live.activeTurn, cost: live.cost.snapshot(), events };
    this.#tellState(live, message);
    if (batch.some(e => !e.parentCallId && ['session.title', 'session.status', 'turn.start', 'turn.end'].includes(e.type))) {
      if (batch.some(e => e.type === 'turn.end')) this.#registry.policy(live.backendId).invalidateUsage?.(this);
      this.#changed(live.backendId, true, false);
    }
    for (const client of live.clients) {
      if (this.#live.get(live.key) !== live) break;
      client(message);
    }
    if (live.session.needsReconnect && sessionResting(live) && !this.#installing.has(live.backendId)) {
      queueMicrotask(() => {
        if (this.#disposed || !live.session.needsReconnect || this.#live.get(live.key) !== live || this.#installing.has(live.backendId)) return;
        this.#reserve({ id: live.backendId }, this.#vendor, { kind: 'network', recover: true, listeners: new Set() }).catch(error => this.#debug(error.message));
      });
    }
    if ((!this.#idleMs || this.#live.size > this.#maxLive) && live.session.status === 'idle') this.#reap();
    this.hive?.look();
  }

  #log(live, event) {
    if (event.type === 'session.reset' && !event.parentCallId) {
      live.feed.trim(live.feed.head);
      live.settled.clear();
    }
    (live.sandbox ??= new SandboxLinks()).accept(event);
    live.activity.apply(event);
    if (!event.parentCallId && event.type === 'rate-limit') {
      const window = event.info.windows.find(w => w.name === 'seven_day');
      if (Number.isFinite(window?.utilization)) live.weekly = {
        left: Math.max(0, Math.min(100, Math.round(100 - window.utilization * 100))), resetsAt: window.resetsAt,
      };
    }
    if (!event.parentCallId && event.type === 'context.capacity') live.contextUsage = { ...live.contextUsage, max: event.contextWindow };
    if (!event.parentCallId && event.type === 'context.usage') {
      const { used, max } = event.usage ?? event;
      live.contextUsage = { used, max: max ?? live.contextUsage?.max };
    }
    if (event.type === 'permission.settled') live.settled.set(event.requestId, event.outcome);
    retain(live, live.feed.append(event, notesOf(event)), event);
  }

  #tellState(live, { instanceId, activeTurn, cost }) {
    const state = { type: 'host.state', instanceId, activeTurn, cost, activity: live.activity.current };
    const restored = recovery(live);
    if (restored.length) state.recovery = restored;
    const text = JSON.stringify(state);
    if (text === live.state && live.statePos > live.feed.floor) return;
    live.state = text;
    const floor = live.feed.floor;
    live.statePos = live.feed.append(state, notesOf(state));
    if (live.feed.floor > floor) this.#tellState(live, state);
  }

  async #presence(drivers) {
    let rows = await this.list({ only: [] });
    const missing = rows.filter(row => row.unknown).map(row => row.id);
    if (missing.length) rows = await this.list({ only: missing });
    const agents = rows.filter(row => row.enabled !== false && row.installed && row.auth !== 'missing').map(({ id, label }) => ({ id, label }));
    const sessions = [...this.#live.values()].map(live => ({
      agent: live.backendId,
      busy: !sessionResting(live),
      waiting: live.session.status === 'requires-action' || live.asks.list().length > 0 || live.pendingPermissions.size > 0,
    }));
    for (const driver of drivers) {
      agents.push(...await driver.agents());
      sessions.push(...driver.sessions());
    }
    return { name: this.state.name.value, phone: this.#phone, agents, sessions };
  }
  #recovery() {
    return {
      current: live => !this.#disposed && this.#live.get(live.key) === live,
      receive: (live, batch) => this.#receive(live, batch),
      restore: async (live, settings) => {
        await this.#setUp(live.key, settings);
        await live.commands.discover(true).catch(error => this.#debug(error.message));
        const mode = currentMode(live);
        this.#publish(live, [{ type: 'session.status', status: live.session.status },
          ...(mode ? [{ type: 'mode.changed', modeId: mode }, { type: 'configuration.changed' }] : [])]);
        this.#readContext(live);
      },
      retire: async live => {
        if (this.#live.get(live.key) === live) await this.close(live.key);
      },
    };
  }

  async #setUp(key, { model, mode, effort } = {}) {
    for (const [what, value, set] of [['model', model, () => this.setModel(key, model)], ['mode', mode, () => this.setMode(key, mode)], ['effort', effort, () => this.setEffort(key, effort)]]) {
      if (value) await Promise.resolve().then(set).catch(error => this.#logger?.warn?.(`agents: ${key} did not take its usual ${what} (${cleanAgentDiagnostic(error.message)})`));
    }
  }


  #rememberWorkspace(key, record) {
    this.#closedLogs.delete(key);
    this.#closedLogs.set(key, record);
    if (this.#closedLogs.size > CLOSED_LOGS) this.#closedLogs.delete(this.#closedLogs.keys().next().value);
  }

  #end(live, reason) {
    this.notifications?.events.end(live, reason);
    this.#rememberWorkspace(live.key, { cwd: live.session.cwd, sandbox: live.sandbox });
    live.route?.close();
    live.lent?.end();
    this.#changed(live.backendId, true, false);
    live.feed.append({ type: 'host.closed', reason });
    this.node.feeds.delete(`s/${live.key}`);
    for (const client of live.clients) client({ op: 'closed', key: live.key, reason });
  }

  #updateMetadata(live, batch, replay = false) {
    for (const event of batch) {
      if (event.parentCallId) continue;
      if (event.type === 'session.reset') live.nativePending = 0;
      if (event.type === 'pending.changed') live.nativePending = event.items?.length;
      live.titles.observe(event, replay);
      if ((event.type === 'session.ready' || event.type === 'model.changed') && event.model !== undefined) live.model = live.route?.current ?? event.model;
    }
  }

  #updateAsks(live, batch) {
    for (const event of batch) {
      if (event.type === 'permission.request') live.asks.permission(permissionOf(event.request), event.parentCallId);
      else if (event.type === 'question.request') live.asks.question(event.request, event.parentCallId);
      else if (event.type === 'permission.settled' || event.type === 'question.settled') live.asks.settle(event.requestId);
      else if (!event.parentCallId && event.type === 'turn.end') live.asks.clearParent();
      else if (!event.parentCallId && event.type === 'session.reset') live.asks.clear();
    }
    if (live.session.status === 'disposed') live.asks.clear();
  }

  #updateTurns(live, batch) {
    for (const event of batch) {
      if (event.parentCallId) continue;
      if (event.type === 'session.reset') {
        live.openTurns.clear();
        live.activeTurn = null;
      }
      if (event.type === 'turn.start') {
        const previous = live.openTurns.get(event.turn);
        if (previous) previous.ambiguous = true;
        live.activeTurn = { turn: event.turn, turnToken: ++live.turnToken };
        live.openTurns.set(event.turn, { turnToken: live.turnToken, ambiguous: previous !== undefined });
      } else if (event.type === 'turn.end') {
        const ended = live.openTurns.get(event.turn);
        if (!ended || ended.ambiguous) continue;
        live.openTurns.delete(event.turn);
        if (live.activeTurn?.turnToken === ended.turnToken) live.activeTurn = null;
        const cancellation = live.cancellation;
        if (cancellation?.target.turnToken === ended.turnToken && !cancellation.turnState?.ambiguous) {
          cancellation.ended = true;
          if (cancellation.receipt) clearTimeout(cancellation.timer);
          if (cancellation.receipt?.outcome === 'confirmed') live.cancellation = undefined;
        }
      }
    }
  }

  #targets(live, target) {
    return this.#live.get(live.key) === live && target?.instanceId === live.instanceId && target.turnToken === live.activeTurn?.turnToken;
  }

  #finishCancel(live, record, receipt) {
    const result = { ...receipt, cancelId: record.cancelId, target: record.target };
    record.receipt = result;
    const settled = result.outcome === 'skipped' || (result.outcome === 'confirmed' && record.ended && !record.turnState?.ambiguous);
    if (settled) clearTimeout(record.timer);
    if (live.cancellation === record && settled) live.cancellation = undefined;
    this.#publish(live, [{ ...result, type: 'turn.cancel.receipt', time: Date.now() }]);
    this.#drain(live);
    return result;
  }

  #relay(live, event) {
    event = modeEvent(live, event);
    if (live.route && (event.type === 'session.ready' || event.type === 'model.changed')) {
      event = { ...event, model: live.route.current };
    }
    let images = event.images;
    if (event.type === 'user.message' && live.inputImages.has(event.id)) {
      const { refs, layout } = live.inputImages.get(event.id);
      if (!images?.length) images = refs;
      else layout.ids = images.map(image => image.id);
      event = { ...event, imageMarks: layout.marks };
      live.inputImages.delete(event.id);
    }
    if (!IMAGE_EVENTS.has(event.type) || !images?.length) return event;
    return {
      ...event,
      images: images.map(ref => {
        live.images.delete(ref.id);
        live.images.set(ref.id, ref);
        if (live.images.size > MAX_IMAGES) live.images.delete(live.images.keys().next().value);
        return imageOf(ref);
      }),
    };
  }

  #require(key) {
    const live = this.#live.get(key);
    if (live === undefined) throw new AgentError('not-live', 'this session is no longer running on the host');
    return live;
  }

  #capability(key, name, lacks) {
    const capability = this.#require(key).session.capabilities[name];
    if (capability === undefined) throw new AgentError('unsupported', `this session ${lacks}`);
    return capability;
  }

  #method(key, name, method, lacks) {
    const capability = this.#require(key).session.capabilities[name];
    if (typeof capability?.[method] !== 'function') throw new AgentError('unsupported', `this session ${lacks}`);
    return capability;
  }

  #idle(live) {
    if (live.sessionReload || live.refreshingMcp || this.#installing.has(live.backendId)) return false;
    return !live.attaching && !live.clients.size && !live.feed.readers.size && Date.now() >= live.awaited &&
      (sessionResting(live) || live.session.status === 'disposed');
  }

  #reap() {
    const cutoff = Date.now() - this.#idleMs;
    for (const live of this.#live.values()) if (live.feed.readers.size > 0) live.lastActive = Date.now();
    const idle = [...this.#live.values()].filter(live => this.#idle(live)).sort((a, b) => a.lastActive - b.lastActive);
    for (const live of idle) {
      if (this.#live.size <= this.#maxLive && this.#idleMs && live.lastActive >= cutoff) break;
      void this.close(live.key);
    }
  }
}
