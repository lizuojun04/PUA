import { inspectAgy } from './native-agent.js';
import { SharedAcp } from './shared-acp.js';
import { replaceSessions, requireResting, resting as sessionResting } from './harness-maintenance.js';
import { HarnessUpdates } from './harness-updates.js';
import { sharedCodex, daemonEnv } from './codex-runtime.js';
import { inspectCodex } from './codex-maintenance.js';
import { dshReplay, steerDsh } from './dsh-steer.js';
import { dshHistory } from './dsh-history.js';
import { GatewaySessions } from './gateway-sessions.js';
import { largeCodexPreview } from './codex-preview.js';
import { SessionLibrary, titleEvent } from './session-library.js';
import { reviewWith } from './session-review.js';
// Live external-agent sessions on this host (Claude Code, Codex, ACP agents).
//
// A session belongs to the host, not to an App connection: it keeps running
// when the phone disconnects, and a reconnecting client attaches to the same
// one and receives its event log. Every session's events are kept as one log
// (the backend's history seed, then live events); stream deltas and live tool
// output are dropped from it once their message or result settles, so a
// reattach replays settled facts plus whatever is still streaming.
//
// Events leave the hub as JSON, so an image ref in an event becomes a
// descriptor ({id, width, height, mediaType?, name?}); the ref itself stays
// here (the newest MAX_IMAGES per session) for the image route to read.
// Images a client attaches to an input are staged as files the backend reads
// (image-input.js) and are described the same way in that input's echo.
//
// Nothing here retries: a submission the backend refused is reported as
// refused, and an input whose delivery is unknown is never sent again.
//
// A cancel names the turn the client saw ({instanceId, turnToken}); a stale
// target is skipped without calling the backend. From the cancel until the
// backend confirms it and the target's own turn.end arrives, new input is
// refused. Turns are tracked by the backend's turn number, so a number started
// again while still open is ambiguous: no later end can prove which one ended,
// and a cancellation of it stays fenced until the session is closed.
//
// Claude and Codex queue input sent while a turn runs; an ACP agent takes one
// prompt at a time, so the hub keeps that queue for it (#hold, #drain) and
// announces it with the same `pending.changed` events the native queues emit.
import { createHash, randomUUID } from 'node:crypto';
import { accessSync, constants, existsSync, mkdirSync, mkdtempSync, statSync } from 'node:fs';
import { mkdir, rm, stat, writeFile } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { isAbsolute, join } from 'node:path';
import { HarnessRegistry, bundledHarnesses, presetCommand, loginOptions, multiProviderRoute } from './harness-registry.js';
import { CliEnvironmentManager, fallbackLocateExecutable, normalizeEnv, pathKeyOf, splitPathEnv } from './cli-env.js';
import { launchOptions, normalizeArgs } from './launch-args.js';
import { CliPaths } from './cli-paths.js';
import { WslScanner, indexWslMatches } from './wsl-scan.js';
import { uninstallPlan } from './agent-uninstall.js';
import { installationOf, installAgent } from './agent-install.js';
import { CustomAcpAgents, customAgentRow } from './custom-acp.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { activeApiKey, API_KEY_BACKENDS, listApiKeys, removeApiKey, saveApiKey, useApiKey } from './api-keys.js';
import { attachCustomAcpEnv, channelHomeSlug, cleanChannelHome, resolveAcpChannelEnv } from './acp-env.js';
import { detectOAuth, nativeProtocolOf } from './oauth-detect.js';
import { Asks, permissionOf } from './asks.js';
import { AgentError } from './errors.js';
import { createHandoff } from './handoff.js';
import { decodeImages, imageLimits, StagedImages } from './image-input.js';
import { AgentLogin } from './login.js';
import { Neighbours } from './neighbours.js';
import { PeerServer } from './peer-server.js';
import { PeerDefaults } from './peer-defaults.js';
import { Peers } from './peers.js';
import { Rooms } from './rooms.js';
import { activeChannelSummary, listChannelModels, ModelChannels, targetIdsOf } from './channels.js';
import { SessionCost } from './session-cost.js';
import { DEFAULT_MODE_OPTION, isAutoApprovablePermission, isBypassMode, SessionModes, SYNTHETIC_BYPASS_OPTION } from './session-modes.js';
import { SessionSettings } from './session-settings.js';
import { FileUploads } from './file-upload.js';
import { readInstructionFile, writeInstructionFile } from './instruction-files.js';
import { newId } from '../hive/feed.js';
import { Node } from '../hive/node.js';

export { AgentError };


// What hosts tell each other is about sessions that end with this run.
const NO_JOURNAL = { push() {}, flat: () => [] };
// Feeds this host may relay for another node: hive presence, agent-to-agent talk, rooms, and
// node messages; never another host's private session feeds (`s/...`).
const RELAYED_FEED = /^(?:hive$|talk$|t\/|to\/)/;
const DETECT_TTL_MS = 30_000;
const DETECT_TIMEOUT_MS = 20_000;
const PHONE_ACP_DETECT_TIMEOUT_MS = 45_000;
const ENV_REFRESH_DEBOUNCE_MS = 2_000;
const TIMED_OUT = Symbol('timed-out');
const MAX_LOG = 20_000;
const CLOSED_LOGS = 16, CLOSED_LOG_MESSAGES = 50;
const MAX_IMAGES = 200;
// Messages an ACP session holds for after its turn; more than this is not a queue anyone reads.
const MAX_QUEUED = 20;
/** What changes the context's size or its window. */
const CONTEXT_MOVES = new Set(['turn.end', 'compaction.end', 'model.changed']);
/** What an event supersedes in the session's feed once it is there (hive/feed.js). */
const notesOf = event => {
  switch (event.type) {
    case 'assistant.delta': return { k: `a/${event.attemptId}` };
    case 'assistant.attempt.end': return { x: `a/${event.attemptId}` };
    case 'tool.output': return { k: `o/${event.parentCallId ?? ''}/${event.callId}` };
    case 'tool.result': return { x: `o/${event.parentCallId ?? ''}/${event.callId}` };
    case 'context.usage': case 'host.state': return { k: event.type, x: event.type };
  }
  return undefined;
};
const textOf = event => (event.blocks ?? []).filter(block => block.type === 'text').map(block => block.text).join('');
/** User/assistant messages extracted from a live log or saved preview, for peer `read`. */
const peerMessagesOf = events => events.flatMap(event => {
  if (event.parentCallId !== undefined) return [];
  if (event.type === 'user.message') return [{ id: event.id, who: 'asked', text: event.text }];
  const text = event.type === 'assistant.message' ? textOf(event) : '';
  return text ? [{ id: event.anchor ?? event.attemptId, who: 'said', text }] : [];
});
/** A session's retained events, without what only feed readers are told. */
const logOf = live => [...live.feed.entries.values()].map(([, event]) => event).filter(event => !event.type.startsWith('host.'));
const FOLLOW_GRACE_MS = 15_000; // from a session's view to its reader
const IMAGE_EVENTS = new Set(['user.message', 'assistant.message', 'tool.result']);
// Capabilities the App only needs to know exist.
const FLAGS = ['permissions', 'questions', 'compact', 'init', 'context', 'tasks', 'account', 'fork', 'rewind', 'goals', 'subagents', 'rename'];
// Optional methods of a capability, each its own flag: a session may have one without the other.
const METHODS = { subagentHistory: ['subagents', 'history'], mcpReconnect: ['mcp', 'reconnect'], mcpToggle: ['mcp', 'toggle'] };

const withTimeout = (promise, ms, fallback) => {
  let timer;
  return Promise.race([promise, new Promise(resolve => { timer = setTimeout(() => resolve(fallback), ms); })])
    .finally(() => clearTimeout(timer));
};

const kindOf = id => (id.startsWith('acp:') ? 'acp' : 'native');
const optional = (name, value) => (value === undefined ? {} : { [name]: value });
const levelOf = level => ({ id: level.id, label: level.label, ...optional('description', level.description) });
const commandOf = command => ({ name: command.name, ...optional('description', command.description), ...optional('argumentHint', command.argumentHint) });
const imageOf = ref => ({ id: ref.id, width: ref.width, height: ref.height, ...optional('mediaType', ref.mediaType), ...optional('name', ref.name) });
const commandsOf = async capabilities => (capabilities.commands === undefined ? [] : (await capabilities.commands.list().catch(() => [])).map(commandOf));



/** Synchronous PATH/file existence check without spawning the CLI. */
function commandExistsOnPath(command, env = process.env) {
  const candidates = [];
  if (isAbsolute(command) || command.includes('/') || command.includes('\\')) {
    candidates.push(command);
  } else {
    const names = process.platform === 'win32'
      ? (/\.(?:exe|cmd|bat|ps1)$/i.test(command) ? [command] : [`${command}.exe`, `${command}.cmd`, `${command}.bat`, `${command}.ps1`, command])
      : [command];
    for (const dir of splitPathEnv(env[pathKeyOf(env)] ?? '')) {
      for (const name of names) candidates.push(join(dir, name));
    }
  }
  for (const file of candidates) {
    try {
      if (!statSync(file).isFile()) continue;
      accessSync(file, process.platform === 'win32' ? constants.F_OK : constants.X_OK);
      return true;
    } catch { /* check next */ }
  }
  return false;
}

export class AgentHub {
  #library;
  #sharedAcp = new SharedAcp();
  #dataRoot;
  #inbox;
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
  #scanWsl = true;
  #cliPaths;
  #launchArgs;
  #cliEnv;
  #wslScanner;
  #sessionModes;
  #detected = new Map();
  #detecting = new Set();
  #detectPending = new Map();
  #detectSeq = new Map();
  #querying = new Set();
  #catalogs = new Map();
  #live = new Map();
  #closedLogs = new Map(); // recently evicted/closed session key -> last messages, so peer read survives maxLive eviction
  #opening = Promise.resolve();
  #starting = 0;
  #closing = new Set();
  #slotWaiters = new Set(); // peer/room opens waiting for a busy session to finish and free a #maxLive slot
  #waitingRequesters = new Map(); // requesterKey -> count of in-flight slot waits (breaks mutual peer slot deadlock)
  #uncleaned = new Set(); // StagedImages of retired sessions whose removal failed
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
      this.#catalogs.delete(id);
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
  #load;
  #gatewaySessions = new GatewaySessions();
  #gatewayFactory;
  #gatewayModule;
  #gateway;
  #pinnedGatewayRoutes = new Map(); // backendId -> pre-switch gateway route snapshot kept alive for running gateway sessions
  #specs = new Map();
  #baseCommands = new Map();
  #cachedLogin = new Map();
  #mcpServers;
  mcpAccess;
  #mcpKeys = new Map(); // hub key -> the MCP key its reopened sessions keep
  #channels;
  #channelOps = Promise.resolve(); // one channel change at a time: each reads, then writes, several stores
  #disposed = false;
  #peers; // how its sessions talk to each other, when the host lets them
  #peerServer;
  #peerDefaults; // what sessions opened for each other start with
  #registry;
  #peerDrivers;
  #neighbours;
  /** This host among the nodes it is linked to; each live session is its feed `s/<key>`. */
  node = (() => {
    const id = newId();
    return new Node(id, {
      journal: NO_JOURNAL,
      may: (_peer, feed) => {
        const i = feed.indexOf('/');
        return i > 0 && (feed.slice(0, i) === id || RELAYED_FEED.test(feed.slice(i + 1)));
      },
    });
  })();

  /**
   * `mcpServers(cwd, key)`: MCP servers a session opened in `cwd` gets (ask_dsh); `key` survives reopening it in this hub.
   * `adapters`: extra native backends with id, descriptor, detect(host) and open(target, host).
   * Optional catalog, focus, extension and dispose hooks belong to the backend, not its sessions.
   * `peers`: its sessions may talk to each other, and to those of these further drivers (peers.js).
   */
  constructor({ dataRoot, logger, appVersion, maxLive, idleMs, installTimeoutMs, load, gatewayFactory, mcpServers, mcpAccess, adapters = [], onExtensionChange, peers, cliEnv, wslScanner } = {}) {
    // Native phone launchers set these paths; an observer's platform cannot identify this host.
    this.#phone = Boolean(process.env.DSH_GO_RUNTIME_ROOT?.trim() || process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR?.trim());
    // Phone launchers run inside the OS app sandbox, even when parent Node has a non-root UID
    // (Android Direct mode spawns native CLIs under proot -0 fake root). Claude Code refuses
    // bypassPermissions under UID 0 unless IS_SANDBOX is set.
    if (this.#phone) process.env.IS_SANDBOX ??= '1';
    this.#dataRoot = dataRoot;
    this.#library = new SessionLibrary(dataRoot);
    this.#custom = new CustomAcpAgents(dataRoot);
    this.#cliPaths = new CliPaths(dataRoot);
    this.#launchArgs = new CliPaths(dataRoot, 'launch-args.json', normalizeArgs);
    this.#cliEnv = cliEnv ?? new CliEnvironmentManager();
    this.#wslScanner = wslScanner ?? new WslScanner({ dataRoot });
    this.#logger = logger;
    this.#appVersion = appVersion;
    this.#installTimeoutMs = installTimeoutMs;
    this.#maxLive = maxLive ?? (this.#phone ? 2 : 4);
    this.#idleMs = idleMs ?? (this.#phone ? 10 : 30) * 60_000;
    this.#settings = new SessionSettings(dataRoot, { idleMinutes: this.#idleMs / 60_000, maxLive: this.#maxLive });
    this.#sessionModes = new SessionModes(dataRoot);
    this.#load = load ?? bundledHarnesses;
    this.#gatewayFactory = gatewayFactory ?? (() => import('./gateway.js'));
    this.#mcpServers = mcpServers;
    this.mcpAccess = mcpAccess;
    this.#registry = new HarnessRegistry(adapters, onExtensionChange);
    this.#peerDrivers = peers;
    if (peers) {
      this.#peers = new Peers([this.#driver(peers), ...peers], { logger });
      this.#peerDefaults = new PeerDefaults(dataRoot);
      this.#peerServer = new PeerServer(this.#peers, dataRoot);
      this.#peers.rooms = new Rooms({ node: this.node, peers: this.#peers, dataRoot, logger, phone: this.#phone });
      this.#peers.folder = path => this.#folder(path);
      this.#neighbours = new Neighbours({ node: this.node, peers: this.#peers, rooms: this.#peers.rooms, logger });
    }
    this.#reaper = setInterval(() => this.#reap(), 60_000);
    this.#reaper.unref?.();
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
    // Never fall back to direct mode or inject the real upstream API key before the gateway starts.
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
    if (!this.mcpAccess?.restrictPeers) return env;
    // CLI workspaces and session files stay visible. Only the selected
    // backend's explicit channel may inject model credentials.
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
    const backendId = `acp:${spec.key}`;
    const wrapped = this.#applyCommandOverride(presetCommand(spec, {
      inbox: () => process.platform === 'linux' ? this.#inbox ??= mkdtempSync(join(tmpdir(), 'pua-')) : undefined,
      module, root: this.#dataRoot, debug: this.#debug, env: () => this.#cliEnvDelta(backendId),
      channelEnv: () => this.#resolveAcpEnv(module, backendId), dataDir: () => this.#dataDir(backendId),
      channels: () => this.#getChannels(module), gateway: () => this.#gatewaySessions.endpoint(backendId, this.#gateway?.endpointFor(backendId)),
    }), backendId, true);
    this.#specs.set(backendId, wrapped);
    return wrapped;
  }

  #wrapCustomSpec(module, spec) {
    const backendId = `acp:${spec.key}`;
    const wrapped = this.#applyCommandOverride(
      attachCustomAcpEnv(spec, () => ({ ...this.#cliEnvDelta(backendId), ...this.#resolveAcpEnv(module, backendId) })),
      backendId,
      true,
    );
    this.#specs.set(backendId, wrapped);
    return wrapped;
  }

  // An adapter may offer a settings surface in addition to its sessions.
  // The hub owns its lifetime. The app never starts a harness directly.
  async focus(id) {
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    await Promise.all(this.#registry.all().map(adapter => adapter.focus?.(adapter.id === id && !this.#installing.has(id))));
  }

  async refreshMcpSources() {
    if (!this.mcpAccess?.refreshSources) return;
    const sources = this.#registry.all().filter(adapter => adapter.mcpCatalog);
    await this.mcpAccess.refreshSources(await Promise.all(sources.map(adapter => adapter.mcpCatalog())));
  }

  extensions() {
    return Object.fromEntries(this.#registry.all().flatMap(adapter =>
      adapter.extension ? [[adapter.id, adapter.extension]] : []));
  }

  async #backends() {
    this.#module ??= this.#load().then(async module => {
      this.#vendor = module;
      const map = await this.#registry.load(module, {
        root: this.#dataRoot, peers: this.#peerDrivers, custom: await this.#custom.list(),
        preset: spec => this.#wrapPresetSpec(module, spec), user: spec => this.#wrapCustomSpec(module, spec),
      });
      return { module, backends: map };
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

  #host(backendId, cwd, locale, mcpServers, { envSnapshot } = {}) {
    const logger = this.#logger;
    const hub = this;
    const overridePath = this.#cliPaths.getSync(backendId);
    const isAcp = kindOf(backendId) === 'acp';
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
      mcpServers,
      // ACP backends receive synthesized cliEnv through their live `spec.env` Proxy
      // so `catalog` keeps observing dynamic API-key and channel switches.
      ...(env ? { env } : {}),
      ...(envSnapshot?.loginPath !== undefined ? { loginPath: envSnapshot.loginPath } : {}),
      ...(overridePath ? { executableOverride: overridePath } : {}),
      ...launchOptions(backendId, this.#launchArgs.getSync(backendId)),
      ...(backendId === 'codex' && !this.#phone && { sharedCodex }),
      ...(!this.#phone && process.platform !== 'win32' && ['acp:agy', 'acp:opencode'].includes(backendId) && {
        sharedAcp: (launch, Connection) => this.#channels?.resolveForBackend(backendId)
          ? undefined : this.#sharedAcp.prepare(backendId, launch, Connection, this.#dataRoot),
      }),
      // proot has neither bubblewrap nor Landlock.
      ...(this.#phone ? { sandboxAvailable: false } : {}),
      dataDir: this.#dataDir(backendId),
      appVersion: this.#appVersion,
      locale: () => (locale === 'en' ? 'en' : 'zh'),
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
      get tokenStore() { return hub.#tokens ??= hub.#vendor.fileChannelTokens(undefined, hub.#debug); },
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
      } catch { /* fall through to missing override */ }
      return { missingOverride: overridePath };
    }
    const envVar = this.#registry.policy(backendId).executable;
    if (envVar && typeof env[envVar] === 'string' && env[envVar].trim()) {
      try {
        const found = locate(command || env[envVar].trim(), { env, envVar });
        if (found?.executablePath) return { ...found, source: found.source ?? 'env', offPath: false };
      } catch { /* fall through */ }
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
      try { version = module.readPackageVersion(located.shimTarget ?? located.executablePath) ?? undefined; } catch { /* ignore */ }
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
      this.#scanWsl = saved.scanWsl ?? true;
    } catch { /* fall back to defaults */ }
    this.#settingsSynced = true;
  }

  /** Every backend with detection and optional WSL snapshot (`routes.js`, `commands.js`). */
  async listSnapshot({ locale, refresh = false, cwd = process.cwd(), only, mode, wsl } = {}) {
    if (only !== undefined && (!Array.isArray(only) || only.some(id => typeof id !== 'string' || !id || id.length > 128))) {
      throw new AgentError('bad-request', 'only must be an array of backend ids');
    }
    if (mode !== undefined && mode !== 'fast' && mode !== 'full') {
      throw new AgentError('bad-request', 'mode must be fast or full');
    }
    if (wsl !== undefined && typeof wsl !== 'boolean') {
      throw new AgentError('bad-request', 'wsl must be a boolean');
    }
    const { module, backends } = await this.#backends();
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    await this.#syncSettingsOnce();
    await this.#cliPaths.all().catch(() => {});
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');

    const fast = mode === 'fast';
    const probesAny = only === undefined || only.length > 0;
    const includeWsl = wsl === false ? false : wsl === true ? true : probesAny;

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

    const shouldRefreshWsl = refresh && (only === undefined || wsl === true) && !fast;
    const wslPromise = includeWsl
      ? this.#wslScanner.scan({ enabled: this.#scanWsl, refresh: shouldRefreshWsl, fast }).catch(() => ({
        available: false,
        enabled: this.#scanWsl,
        distros: [],
      }))
      : Promise.resolve(undefined);

    const rowsPromise = Promise.all([...backends.values()].map(async backend => {
      if (existsSync(this.#disabledFile(backend.id))) {
        return { id: backend.id, label: backend.descriptor.label, kind: kindOf(backend.id),
          installed: false, status: 'not-installed', externalEnabled: false };
      }
      const host = this.#host(backend.id, cwd, locale, undefined, { envSnapshot });
      const lang = host.locale();
      let cached = this.#detected.get(backend.id);
      // A cache-only sidebar poll must notice an external uninstall too.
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
      if (selected && !cacheFresh && !backend.bundled) {
        if (fast) {
          detection = this.#locateFast(backend, module, envSnapshot);
        } else {
          detection = await this.#detect(backend, host, { refresh, cwd, locale: lang, envSnapshot, module });
        }
      }
      const uninstall = backend.distribution?.uninstall() ?? uninstallPlan(backend.id, this.#dataRoot);
      const install = detection?.installed === false && detection?.status !== 'checking' && (backend.distribution
        ? { kind: 'bundled', version: 'APK' } : installationOf(backend.id, module));
      const apiKey = API_KEY_BACKENDS.has(backend.id) ? activeApiKey(this.#dataDir(backend.id), backend.id) : undefined;
      const activeChannel = activeChannelSummary(join(this.#dataRoot, 'model-channels.json'), id => this.#dataDir(id), backend.id);
      const oauth = detectOAuth(backend.id, {
        dataDir: this.#dataDir(backend.id),
        cachedStatus: this.#registry.policy(backend.id).cacheLogin ? this.#cachedLogin.get(backend.id) : undefined,
      }).status;
      const overridePath = this.#cliPaths.getSync(backend.id);
      return {
        id: backend.id,
        label: backend.descriptor.label,
        ...optional('maintenance', this.#installing.get(backend.id)?.kind),
        ...optional('settingsPage', backend.descriptor.settingsPage),
        kind: kindOf(backend.id),
        ...(backend.id.startsWith('acp:custom-') ? { custom: true } : {}),
        ...(detection ?? { unknown: true }),
        ...(overridePath ? { overridePath } : {}),
        // Claude's in-session login needs a browser callback on the host and pi's a terminal,
        // which the App cannot give: it signs them in on the host (login.js).
        ...(this.#registry.policy(backend.id).loginInSession === false ? { loginInSession: false } : {}),
        ...(uninstall ? { uninstallTarget: uninstall.target }
          : detection?.installed && !backend.bundled && !backend.id.startsWith('acp:custom-') ? { externalEnabled: true } : {}),
        ...(install ? { install: { kind: install.kind, version: install.version } } : {}),
        // What new sessions run on instead of the account sign-in.
        ...(apiKey ? { apiKey } : {}),
        activeChannel,
        oauth,
        // ACP detection may clear its catalog while another list uses the previous result.
        resumable: kindOf(backend.id) === 'acp' ? detection?.installed === true : backend.catalog !== undefined,
      };
    }));

    const [rows, wslSnapshot] = await Promise.all([rowsPromise, wslPromise]);
    const wslIndex = wslSnapshot ? indexWslMatches(wslSnapshot) : undefined;
    const enriched = wslIndex
      ? rows.map(row => {
        const matches = wslIndex.get(row.id);
        return matches?.length ? { ...row, wslMatches: matches } : row;
      })
      : rows;
    // Whoever was just found, or signed in, can be asked from now on.
    if (only?.length !== 0 && !fast) this.#peers?.rooms.look();
    return { backends: enriched, ...(wslSnapshot ? { wsl: wslSnapshot } : {}) };
  }

  /** Every backend with what detection found on this host (array view). */
  async list(options = {}) {
    const { backends } = await this.listSnapshot({ wsl: false, ...options });
    return backends;
  }

  async launchArgs(backendId, args) {
    this.#checkEnabled(backendId);
    const { backends } = await this.#backends();
    if (!backends.has(backendId)) throw new AgentError('unknown-backend', 'unknown backend');
    if (args === undefined) return { args: await this.#launchArgs.get(backendId) ?? '' };
    this.#available(backendId);
    const value = await this.#launchArgs.set(backendId, args);
    this.#catalogs.delete(backendId);
    return { args: value ?? '' };
  }

  /** Persists or clears a custom CLI executable override, clears caches, and re-detects that backend. */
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
    this.#catalogs.delete(backendId);
    this.#vendor?.invalidateScanCache?.();
    this.#cliEnv.invalidate();
    const { backends: rows } = await this.listSnapshot({ locale, cwd, refresh: true, only: [backendId], wsl: false });
    return { backend: backendId, overridePath, item: rows.find(row => row.id === backendId) ?? null };
  }

  #invalidateDetection(id) {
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
    const timeoutMs = this.#phone && kindOf(backend.id) === 'acp' ? PHONE_ACP_DETECT_TIMEOUT_MS : DETECT_TIMEOUT_MS;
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
    const pending = this.#probe(backend, host, { envSnapshot, module }).then(detection => {
      if (!this.#disposed && this.#detectSeq.get(backend.id) === seq) {
        this.#detected.set(backend.id, { at: Date.now(), cwd, locale, detection });
      }
      return detection;
    }).finally(() => {
      if (this.#detectPending.get(key) === pending) this.#detectPending.delete(key);
    });
    this.#detectPending.set(key, pending);
    return pending;
  }

  /** Configuration queries never probe the configured commands. */
  async customAgents() { return (await this.#custom.list()).map(customAgentRow); }

  async addCustomAgent(raw) {
    const { module, backends } = await this.#backends();
    const spec = await this.#custom.add(raw);
    const wrapped = this.#wrapCustomSpec(module, spec);
    const backend = module.createAcpBackend(wrapped);
    this.#registry.register(backend);
    return customAgentRow(spec);
  }

  async removeCustomAgent(id) {
    const { backends } = await this.#backends();
    await this.#custom.remove(id);
    backends.delete(id);
    this.#specs.delete(id);
    this.#baseCommands.delete(id);
    cleanChannelHome(this.#dataRoot, id);
    this.#invalidateDetection(id);
    this.#catalogs.delete(id);
  }

  /** The supported backend's host-managed keys (api-keys.js). */
  async apiKeys(backendId) {
    return listApiKeys((await this.#backends()).module, backendId, this.#dataDir(backendId), this.#debug);
  }

  async saveApiKey(backendId, raw) {
    return this.#changeApiKeys(backendId, (module, dir) => saveApiKey(module, backendId, dir, raw, this.#debug));
  }

  /** `id` null clears the host-managed key override. */
  async useApiKey(backendId, id) {
    return this.#changeApiKeys(backendId, (module, dir) => useApiKey(module, backendId, dir, id, this.#debug));
  }

  async removeApiKey(backendId, id) {
    return this.#changeApiKeys(backendId, (module, dir) => removeApiKey(module, backendId, dir, id, this.#debug));
  }

  async #changeApiKeys(backendId, change) {
    const result = change((await this.#backends()).module, this.#dataDir(backendId));
    // Detection read the route this change replaced.
    this.#invalidateDetection(backendId);
    this.#catalogs.delete(backendId);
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
    if (this.#registry.policy(id).managedLogin) return this.#login.installed(id);
    const command = this.#cliPaths.getSync(id) ?? this.#specs.get(id)?.command;
    if (!command) return false;
    const env = this.#cliEnv.cachedEnv();
    if (typeof this.#vendor?.locateExecutable === 'function') {
      try { return Boolean(this.#vendor.locateExecutable(command, { env })); } catch { /* fall through */ }
    }
    return commandExistsOnPath(command, env);
  }

  #targetView(id, backend, active, gatewayActive) {
    const detection = this.#detected.get(id)?.detection;
    const oauth = detectOAuth(id, {
      dataDir: this.#dataDir(id),
      cachedStatus: this.#registry.policy(id).cacheLogin ? this.#cachedLogin.get(id) : undefined,
    });
    return {
      backend: id,
      label: backend.descriptor.label,
      installed: detection?.installed ?? this.#installedOnDisk(id),
      mode: this.#registry.policy(id).multiple ? 'many' : 'one',
      active,
      account: detection?.auth ?? 'unknown',
      oauth: oauth.status,
      ...(oauth.detail ? { oauthDetail: oauth.detail } : {}),
      nativeProtocol: nativeProtocolOf(id),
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

  /** Model channels (channels.js) and the agents they can go to, as detection last saw them; nothing is started. */
  async channels() {
    return this.#channelOp(async (channels, backends) => {
      const targetIds = targetIdsOf(backends);
      const { channels: rows, activeByBackend, gatewayByBackend } = await channels.snapshot(targetIds);
      return {
        channels: rows,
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
        channels: rows,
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

  channelDsh(id, route) {
    return this.#channelOp((channels, backends) => channels.dsh(id, route, { targetIds: targetIdsOf(backends) }));
  }

  /** The models a service lists for an address and key; the request is not queued behind channel changes. */
  async channelModels(raw) {
    return { models: await listChannelModels(await this.#channelOp(channels => channels.modelSource(raw))) };
  }

  /** Live connectivity/latency probe for a saved or unsaved channel; never queued behind channel changes. */
  async testChannel(raw) {
    const source = await this.#channelOp(channels => channels.testSource(raw));
    const gwModule = await this.#loadGatewayModule();
    return gwModule.probeChannel(source);
  }

  #channelOp(run) {
    const op = this.#channelOps.then(async () => {
      const { module, backends } = await this.#backends();
      return run(this.#getChannels(module), backends);
    });
    this.#channelOps = op.catch(() => {});
    return op;
  }

  /** Detection read the routes a change may replace. */
  async #changeChannels(run) {
    try { return await this.#channelOp(run); }
    finally {
      for (const id of targetIdsOf(this.#registry.backends)) {
        this.#invalidateDetection(id);
        this.#catalogs.delete(id);
      }
    }
  }

  async setExternalEnabled(backendId, enabled) {
    return this.#removeOrToggle(backendId, { enabled });
  }

  async uninstall(backendId, target) {
    return this.#removeOrToggle(backendId, { target });
  }

  async #removeOrToggle(backendId, { target, enabled }) {
    const { module, backends } = await this.#backends();
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (!backends.has(backendId)) throw new AgentError('unsupported', 'Unknown agent');
    if (this.#installing.has(backendId)) throw new AgentError('agent-busy', 'Agent maintenance in progress');
    // Reserve the backend before waiting for a start already inside #opening.
    const job = { kind: enabled === undefined ? 'uninstall' : 'availability', removing: true };
    this.#maintenanceRevision++;
    this.#installing.set(backendId, job);
    job.promise = this.#opening.then(async () => {
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
      if (this.#liveCount(backendId) || this.#login.signingIn(backendId)) {
        throw new AgentError('agent-busy', 'Close active sessions and finish sign-in first');
      }
      await this.#sharedAcp.resting(backendId);
      const adapter = backends.get(backendId);
      const plan = adapter.distribution?.uninstall() ?? uninstallPlan(backendId, this.#dataRoot);
      if (enabled !== undefined) {
        if (!enabled && (plan || adapter.bundled || backendId.startsWith('acp:custom-'))) {
          throw new AgentError('uninstall-unavailable', 'This agent is managed separately');
        }
        try {
          if (enabled) await rm(this.#disabledFile(backendId), { force: true });
          else {
            await this.#sharedAcp.stop(backendId);
            await mkdir(join(this.#dataRoot, 'disabled-agents'), { recursive: true, mode: 0o700 });
            await writeFile(this.#disabledFile(backendId), '', { mode: 0o600 });
          }
        } catch { throw new AgentError('agent-setting-failed', 'Cannot save agent availability'); }
        this.#catalogs.delete(backendId);
        this.#invalidateDetection(backendId);
        return { enabled };
      }
      if (!plan || plan.target !== target) throw new AgentError('uninstall-unavailable', 'Installation changed or not managed');
      try {
        await this.#sharedAcp.stop(backendId);
        await adapter.focus?.(false);
        await plan.remove(AbortSignal.any([this.#stopInstall.signal, AbortSignal.timeout(60000)]));
        this.#registry.policy(backendId).afterRemove?.(module);
        return { removed: true };
      } catch (error) {
        throw new AgentError('uninstall-failed', cleanAgentDiagnostic(error.message));
      } finally {
        this.#cliEnv.invalidate();
        module.invalidateScanCache?.();
        this.#invalidateDetection(backendId);
        this.#catalogs.delete(backendId);
      }
    }).finally(() => {
      this.#installing.delete(backendId);
      this.#maintenanceRevision++;
    });
    return job.promise;
  }

  #available(id) {
    if (this.#installing.has(id)) throw new AgentError('agent-busy', 'Agent maintenance in progress');
  }

  get maintenanceRevision() { return this.#maintenanceRevision; }

  async updates(backend, refresh, ifRevision) {
    const revision = this.#maintenanceRevision;
    if (!refresh && ifRevision === revision) return { revision };
    const rows = await this.list({ only: backend ? [backend] : undefined, refresh });
    const env = this.#cliEnv.cachedEnv();
    const updates = await Promise.all(rows.filter(row => row.id !== 'dsh' && (row.installed || this.#installing.has(row.id)) && (!backend || row.id === backend)).map(async row => {
      const checked = await this.#updates.check(row, this.#vendor, this.#dataRoot, env, refresh);
      const job = this.#installing.get(row.id);
      return { backend: row.id, ...checked?.info, ...(job && { maintenance: job.kind ?? 'uninstall' }) };
    }));
    return { revision, updates };
  }

  #resting(id) {
    const lives = [...this.#live.values()].filter(live => live.backendId === id);
    requireResting(lives, this.#peers);
    return lives;
  }

  async #maintain(backend, module, job) {
    const id = backend.id;
    await this.#opening;
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    this.#resting(id);
    await this.#sharedAcp.resting(id);
    const login = job.kind === 'login';
    const reload = job.kind === 'reload';
    const progress = event => {
      job.progress = event;
      for (const listener of job.listeners) listener(event);
    };
    let row, update, sync;
    const codexEnv = () => daemonEnv(this.#cliEnv.cachedEnv(), launchOptions(id, this.#launchArgs.getSync(id)).launchArgs);
    if (login && id === 'codex') {
      sync = await inspectCodex(this.#login.codexFile(), codexEnv(), module, this.#stopInstall.signal);
    } else if (!login && (job.kind === 'update' || reload || module?.acquireCodexHub)) {
      const rows = await this.list({ only: [id], refresh: true });
      row = rows.find(item => item.id === id);
      if (!row || ((job.kind === 'update' || reload) && !row.installed))
        throw new AgentError('update-unavailable', 'The selected installation changed.');
      const env = this.#cliEnv.cachedEnv();
      if (job.kind === 'install' && row.installed && !backend.distribution)
        throw new AgentError('update-unavailable', 'Already installed. Check for updates before updating.');
      if (job.kind === 'update') update = await this.#updates.plan(row, module, this.#dataRoot, env, job.version);
      if (id === 'codex' && row.installed)
        sync = await inspectCodex(row.executablePath, codexEnv(), module, this.#stopInstall.signal);
    }
    if (id === 'acp:agy' && !this.#phone && (login || reload || job.kind === 'update')) {
      const file = row?.executablePath ?? this.#locateForBackend(id, module)?.executablePath;
      sync = await inspectAgy(file, this.#cliEnv.cachedEnv());
    }
    // Device login can take minutes. Keep the current sessions attached while
    // the user signs in, and only replace the process after credentials change.
    if (login && !await job.authenticate()) return;
    if (login) await this.#sharedAcp.resting(id);
    const lives = this.#resting(id);
    return replaceSessions({
      lives, progress,
      current: live => !this.#disposed && this.#live.get(live.key) === live,
      stop: id === 'codex' ? this.#vendor?.closeAllCodexHubs : () => this.#sharedAcp.stop(id),
      receive: (live, batch) => this.#receive(live, batch),
      restore: async (live, settings) => {
        await this.#setUp(live.key, settings);
        this.#publish(live, [{ type: 'session.status', status: live.session.status }]);
        this.#readContext(live);
      },
      retire: async live => {
        if (this.#live.get(live.key) === live) await this.close(live.key, { park: true });
      },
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
    job.promise = this.#maintain(backend, module, job).finally(() => {
      this.#invalidateDetection(id);
      this.#catalogs.delete(id);
      this.#installing.delete(id);
      this.#maintenanceRevision++;
      this.#notifySlot();
      if (this.#idleMs === 0) this.#reap();
    });
    return job.promise;
  }

  /** Concurrent callers may join the exact same operation only. */
  async install(backendId, onProgress, kind = 'install', version) {
    this.#checkEnabled(backendId);
    const { module, backends } = await this.#backends();
    const backend = backends.get(backendId);
    if (!backend || (kind !== 'install' && backendId === 'dsh') || (kind === 'install' && !backend.distribution && !installationOf(backendId, module)))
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
        for (const listener of job.listeners) listener(progress);
      },
    });
    if (result.ok && !this.#disposed) this.#registry.policy(backend.id).afterInstall?.(module, this.#dataRoot);
    return result;
  }

  /** A saved session's recent history read from disk: no agent starts and nothing here is kept. */
  async organize(backendId, sessionId, { action, value, messages, cwd }) {
    const backend = (await this.#backends()).backends.get(backendId);
    if (!backend) throw new AgentError('unknown-backend','Unknown backend');
    const key = backendId + '/' + sessionId;
    await this.#library.ready();
    this.#library.get(key);
    if (action === 'fork') return this.#library.fork(backendId, messages, cwd, value);
    const edit = async () => {
      const live = this.#live.get(key);
      const row = await this.#library.edit(key, action, value, {
        rename: live?.session.capabilities.rename ? title => this.rename(key,title) : undefined,
        remove: async record => {
          if (live && (live.activeTurn || live.session.status !== 'idle' || live.queue.length || live.claiming))
            throw new AgentError('session-active','Finish or stop the turn before deleting');
          await this.close(key);
          if (!record.id || record.nativeId) await backend.catalog?.delete?.(record.nativeId ?? sessionId);
          this.#closedLogs.delete(key);
          this.#mcpKeys.delete(key);
        },
      });
      if (action === 'rename' && live) {
        live.title = row.title;
        this.#publish(live,[titleEvent(row.title)]);
      }
      this.#catalogs.delete(backendId);
      return { deleted:!!row.deleted, title:row.title, archived:!!row.archived, pinned:!!row.pinned };
    };
    // No resume can race the close and the backend's deletion fence.
    const result = this.#opening.then(edit);
    this.#opening = result.catch(() => {});
    return result;
  }

  async review(key, target, messages, focus, lang, signal) {
    const live = this.#require(key);
    const backend = (await this.#backends()).backends.get(target);
    if (!backend || target === live.backendId) throw new AgentError('bad-request','Choose another agent');
    if (this.mcpAccess?.restrictPeers && !await live.lent?.canDelegate())
      throw new AgentError('mcp-denied','Delegation is not granted for this session');
    const answer = await reviewWith(this, target, live.session.cwd, messages, focus, lang,
      AbortSignal.any([signal, AbortSignal.timeout(600_000)]));
    const event = await this.#library.review(key,backend.descriptor.label,answer,logOf(live));
    const current = this.#live.get(key);
    if (current) this.#publish(current,[event]);
    return {};
  }

  async preview(backendId, sessionId, { cwd, limit, before } = {}) {
    this.#checkEnabled(backendId);
    const backend = (await this.#backends()).backends.get(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    const key = backendId + '/' + sessionId;
    const record = (await this.#library.ready()).get(key);
    const branch = await this.#library.open(key);
    if (record?.id && !record.nativeId) return { events: this.#library.project(key,branch,[],true), hasEarlier:false };
    if (backend.catalog?.preview === undefined) throw new AgentError('unsupported', `${backendId} cannot preview a saved session`);
    const nativeId = record?.nativeId ?? sessionId;
    const recent = backendId === 'codex' ? await largeCodexPreview(nativeId, limit, undefined, before) : undefined;
    const preview = recent ?? await backend.catalog.preview(nativeId, { cwd, limit: limit ?? Number.MAX_SAFE_INTEGER });
    // null survives JSON; a session the backend cannot read is not an empty one.
    if (preview === undefined) return null;
    // Project branch history once, on the oldest page. Ordinary SDK logs
    // are paged after projection so tool-heavy turns also fit the channel.
    const events = this.#library.project(key, branch, preview.events, !recent?.next)
      .map(event => (IMAGE_EVENTS.has(event.type) && event.images?.length ? { ...event, images: event.images.map(imageOf) } : event));
    if (recent) return { events, hasEarlier: recent.hasEarlier, next: recent.next };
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

  /** The backend's own session catalog (resume picker), when it has one. */
  async sessions(backendId, { cwd, locale, cached = false, onRefresh, signal } = {}) {
    this.#checkEnabled(backendId);
    const backend = (await this.#backends()).backends.get(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    await this.#library.ready();
    const decorate = rows => {
      // A backend may not index the session until its first turn ends.
      const present = new Map(rows.map(row => [row.id, row]));
      const active = [];
      for (const live of this.#live.values()) {
        if (live.backendId !== backendId || (cwd && live.session.cwd !== cwd) || !live.firstInput || !live.submissions.size) continue;
        const id = live.session.ref.sessionId;
        const saved = present.get(id);
        if (saved?.title && !live.activeTurn) continue;
        present.delete(id);
        active.push({ ...saved, id, cwd: live.session.cwd, title: live.title || saved?.title || live.firstInput,
          updatedAt: live.lastActive, running: !!live.activeTurn });
      }
      return this.#library.list(backendId, cwd, [...active.sort((a,b) => b.updatedAt - a.updatedAt), ...present.values()]);
    };
    const scope = cwd || null;
    let scopes = this.#catalogs.get(backendId);
    // Detection can temporarily clear the catalog without invalidating its successful rows.
    if (backend.catalog === undefined) return decorate(cached ? (scopes?.get(scope)?.rows ?? []) : []);
    if (!scopes) this.#catalogs.set(backendId, scopes = new Map());
    let entry = scopes.get(scope);
    if (!entry) scopes.set(scope, entry = { sequence: 0, committed: 0 });
    const current = () => this.#catalogs.get(backendId) === scopes;
    const query = async () => {
      const sequence = ++entry.sequence;
      if (kindOf(backendId) === 'acp' && typeof this.#vendor?.fileChannelTokens === 'function') {
        await this.#channelOp(channels =>
          channels.syncGatewayForBackend(backendId, target => this.#ensureGateway(target)));
      }
      const query = backend.catalog.list(cwd ? { cwd } : { allProjects: true });
      const querying = query.catch(() => {}).finally(() => this.#querying.delete(querying));
      this.#querying.add(querying);
      const summaries = (await query).map(row => ({
        id: row.id,
        title: backendId === 'acp:dsh' && row.title?.source === 'fallback' ? '' : row.title?.text ?? '',
        cwd: row.cwd,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        model: row.model,
      }));
      const rows = backendId === 'acp:dsh' ? await dshHistory(summaries) : summaries;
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
        // A reentrant request starts a new refresh after this one has finished.
        if (entry.refresh === refresh) entry.refresh = undefined;
        if (current()) for (const receive of refresh.listeners.values()) receive(decorate(entry.rows));
        return result;
      }).finally(() => {
        if (entry.refresh === refresh) entry.refresh = undefined;
        for (const stop of refresh.listeners.keys()) stop();
      });
      // A hit has already returned; its background failure must remain observed.
      refresh.promise.catch(() => {});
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

  /** Open a session (or find the live one) and return its key; attach to receive its events. */
  async start(options) {
    for (;;) {
      // One start at a time: capacity check, eviction, open and publish cannot interleave,
      // but waiting for a busy slot releases `#opening` so other starts/reattaches are never blocked.
      this.#starting++;
      const step = this.#opening.then(() => this.#start(options));
      const finished = () => { this.#starting--; };
      this.#opening = step.then(finished, finished);
      const result = await step;
      if (typeof result === 'string') return result;
      try { await result.wait; }
      finally {
        if (options.requesterKey) {
          const left = (this.#waitingRequesters.get(options.requesterKey) ?? 1) - 1;
          if (left <= 0) this.#waitingRequesters.delete(options.requesterKey);
          else this.#waitingRequesters.set(options.requesterKey, left);
        }
      }
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    }
  }

  async #start({ backendId, target, locale, mode, waitForSlot = false, requesterKey, reload }) {
    this.#checkEnabled(backendId);
    this.#available(backendId);
    // Removing a registration only prevents future processes, not reattachment.
    const requestedKey = target.kind === 'resume' ? `${backendId}/${target.sessionId}` : undefined;
    if (reload) {
      // DSH reads channel patches at startup. Check ownership and retire the
      // old instance in the same tick, inside the normal start queue.
      const live = this.#require(requestedKey);
      if (this.#channels?.resolveForBackend(backendId)?.channel.id !== reload.channelId)
        throw new AgentError('bad-request', 'The active DSH channel changed. Check /channel before retrying');
      if (live.instanceId !== reload.instanceId || live.clients.size !== 1 || live.feed.readers.size ||
          live.session.status !== 'idle' || live.activeTurn || live.claiming || live.queue.length ||
          live.pendingPermissions.size || this.#peers?.expects(live.key)) {
        throw new AgentError('agent-busy', 'Retry /effort when this chat is idle and open in only one window');
      }
      mode = live.desiredMode;
      await this.close(requestedKey);
    }
    if (this.#live.has(requestedKey)) {
      if (mode) await this.#applyStartMode(requestedKey, mode, true);
      return requestedKey;
    }
    await this.settings();
    await this.#library.ready();
    const record = requestedKey && this.#library.get(requestedKey);
    const branch = record?.id ? await this.#library.open(requestedKey) : {};
    if (record?.id || record?.nativeId) target = record.nativeId
      ? {kind:'resume', sessionId:record.nativeId, cwd:record.cwd ?? target.cwd} : {kind:'create',cwd:record.cwd};
    const backend = (await this.#backends()).backends.get(backendId);
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    // A closing process keeps its slot until its dispose resolves.
    for (;;) {
      if (this.#closing.size > 0) {
        await Promise.all(this.#closing);
        continue;
      }
      if (this.#live.size < this.#maxLive) break;
      const victim = [...this.#live.values()].filter(live => this.#idle(live)).sort((a, b) => a.lastActive - b.lastActive)[0]
        ?? [...this.#live.values()].filter(live => this.#parkable(live)).sort((a, b) => a.lastActive - b.lastActive)[0];
      if (victim === undefined) {
        if (!waitForSlot || !this.#canMakeRoom(requesterKey)) {
          throw new AgentError('too-many-sessions', `at most ${this.#maxLive} agent sessions can run on this host at once`);
        }
        if (requesterKey) {
          this.#waitingRequesters.set(requesterKey, (this.#waitingRequesters.get(requesterKey) ?? 0) + 1);
          // Wake any existing waiter that was counting on `requesterKey` finishing on its own.
          this.#notifySlot();
        }
        // Register the waiter before releasing `#opening` so no slot notification between unlock and await is missed.
        return { wait: this.#waitForSlot() };
      }
      await this.close(victim.key, { park: !this.#idle(victim) });
    }
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    let viaGateway = false;
    if (typeof this.#vendor?.fileChannelTokens === 'function') {
      viaGateway = await this.#channelOp(channels =>
        channels.syncGatewayForBackend(backendId, target => this.#ensureGateway(target)));
    }
    const cwd = target.kind === 'create' ? target.cwd : target.cwd ?? process.cwd();
    this.mcpAccess?.observeWorkspace?.(cwd);
    const mcpKey = this.#mcpKeys.get(requestedKey) ?? randomUUID();
    const own = await this.#mcpServers?.(cwd, mcpKey), lent = await this.#peerServer?.lend(this.mcpAccess, backendId);
    const servers = lent ? [...own ?? [], ...lent.server ? [lent.server] : [], ...lent.servers] : own;
    await this.#cliPaths.all().catch(() => {});
    const envSnapshot = await this.#cliEnv.resolve().catch(() => undefined);
    const channel = viaGateway && this.#channels.resolveForBackend(backendId)?.channel;
    const route = channel ? this.#gatewaySessions.create(backendId, channel, this.#gateway.endpointFor(backendId)) : undefined;
    const launch = (next, snapshot) => {
      const open = () => backend.open(next, this.#host(backendId, cwd, locale, servers, { envSnapshot: snapshot }));
      return route ? route.open(open) : open();
    };
    let session;
    try { session = await launch(target, envSnapshot); }
    catch (error) { route?.close(); lent?.end(); throw error; }
    const key = record?.id || record?.nativeId ? requestedKey : `${backendId}/${session.ref.sessionId}`;
    lent?.bind(key);
    if (this.#live.has(key)) {
      route?.close();
      lent?.end();
      // The backend resolved the target to a session that is already live.
      await this.#disposeSession(key, session);
      if (mode) await this.#applyStartMode(key, mode, true);
      return key;
    }
    const startedAt = Date.now();
    const live = {
      created: target.kind === 'create',
      reopen: async next => launch(next, await this.#cliEnv.resolve().catch(() => undefined)),
      route, branch, key, backendId, label: backend.descriptor?.label ?? backendId, session, viaGateway, feed: this.node.feed(`s/${key}`, { maxEntries: MAX_LOG }), awaited: 0, claiming: Boolean(waitForSlot), settled: new Map(), lent, images: new Map(), submissions: new Map(), clients: new Set(), lastActive: startedAt, startedAt,
      staged: new StagedImages(), inputImages: new Map(), cost: new SessionCost(), asks: new Asks(() => this.#peers?.asking()),
      instructionFiles: new Map(),
      queue: [], // For backends without their own queue: inputs waiting for the turn to end, oldest first ({input, staged, sent})
      model: null, title: null,
      desiredMode: undefined, autoApprove: false, syntheticBypass: false, autoApprovedIds: new Set(), pendingPermissions: new Map(), modeEvents: 0,
      instanceId: randomUUID(), turnToken: 0, activeTurn: null, openTurns: new Map(), cancellation: undefined,
      tellsContext: false, contextReads: 0,
    };
    // Events that arrive while the history loads wait for it; their seq
    // orders and deduplicates them against the seed.
    let buffered = [];
    let history;
    try {
      let append = batch => batch;
      live.unsubscribe = session.subscribe(batch => (buffered ? buffered.push(batch) : this.#receive(live, append(batch))));
      let seed = await session.history();
      if (backendId === 'acp:dsh' && target.kind === 'resume' && this.#inbox && !seed.some(e => e.type === 'user.message')) {
        const replay = await dshReplay(this.#inbox, session.ref.sessionId);
        seed = seed.concat(replay.events);
        append = replay.append;
        buffered = buffered.map(append);
      }
      history = this.#library.project(key,branch,seed,true);
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    } catch (error) {
      live.unsubscribe?.();
      route?.close();
      lent?.end();
      this.node.feeds.delete(`s/${key}`);
      await this.#disposeSession(key, session);
      throw error;
    }
    // Publish only a complete seed, then the buffered events past it.
    const watermark = history.reduce((max, event) => (event.seq === undefined ? max : Math.max(max, event.seq)), -Infinity);
    this.#updateTurns(live, history);
    this.#updateMetadata(live, history);
    this.#trackPermissions(live, history);
    live.cost.accept(history);
    for (const event of this.#withContext(live, history)) this.#log(live, this.#relay(live, event));
    this.#tellState(live, { instanceId: live.instanceId, activeTurn: live.activeTurn, cost: live.cost.snapshot() });
    live.feed.onLeft = () => { live.lastActive = Date.now(); this.#notifySlot(); if (this.#idleMs === 0) this.#reap(); };
    this.#live.set(key, live);
    this.#closedLogs.delete(key);
    this.#mcpKeys.set(key, mcpKey);
    for (const batch of buffered) {
      const fresh = batch.filter(event => event.seq === undefined || event.seq > watermark);
      if (fresh.length) this.#receive(live, fresh);
    }
    buffered = null;
    this.#readContext(live);
    const savedMode = mode === undefined && target.kind === 'resume' ? await this.#sessionModes.get(key) : undefined;
    const targetMode = mode ?? savedMode;
    if (targetMode) await this.#applyStartMode(key, targetMode, mode !== undefined);
    if (this.#idleMs === 0) this.#reap();
    return key;
  }

  async #applyStartMode(key, mode, explicit) {
    try { await this.setMode(key, mode); }
    catch (error) {
      this.#logger?.warn?.(`agents: ${key} did not take ${explicit ? 'initial' : 'saved'} mode ${mode} (${cleanAgentDiagnostic(error?.message ?? error)})`);
    }
  }

  /** Attach to a live session: its log so far, then every later batch. */
  attach(key, listener) {
    const live = this.#require(key);
    live.clients.add(listener);
    live.lastActive = Date.now();
    return {
      key, events: logOf(live), submissions: [...live.submissions.values()].map(entry => entry.receipt),
      ...this.#describe(live), detach: () => {
        live.clients.delete(listener);
        live.lastActive = Date.now();
        this.#notifySlot();
        if (this.#idleMs === 0) this.#reap();
      },
    };
  }

  /** A live session for a client that reads its feed: everything but the events. */
  async view(key) {
    const live = this.#require(key), capabilities = await this.capabilities(key);
    if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
    live.awaited = Date.now() + FOLLOW_GRACE_MS;
    if (this.#idleMs === 0) setTimeout(() => this.#reap(), FOLLOW_GRACE_MS + 1).unref?.();
    return { key, feed: `${this.node.id}/s/${key}`, submissions: [...live.submissions.values()].map(entry => entry.receipt), ...this.#describe(live), capabilities };
  }

  // Capabilities can outlive their session. Fence the actual synchronous
  // attachment, after the caller resumes from discovery.
  async prepareAttachment(key) {
    const live = this.#require(key);
    const capabilities = await this.capabilities(key);
    return listener => {
      if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
      return { ...this.attach(key, listener), capabilities };
    };
  }

  async capabilities(key) {
    const live = this.#require(key), { capabilities } = live.session;
    let modes = null;
    if (capabilities.modes !== undefined) {
      const options = [...capabilities.modes.list()];
      if (capabilities.permissions !== undefined && !options.some(option => isBypassMode(option.id))) {
        options.push(SYNTHETIC_BYPASS_OPTION);
      }
      modes = { current: live.desiredMode ?? capabilities.modes.current(), options };
    } else if (capabilities.permissions !== undefined) {
      modes = { current: live.desiredMode ?? 'default', options: [DEFAULT_MODE_OPTION, SYNTHETIC_BYPASS_OPTION] };
    }
    return {
      ...Object.fromEntries(FLAGS.map(name => [name, capabilities[name] !== undefined])),
      ...Object.fromEntries(Object.entries(METHODS).map(([flag, [name, method]]) => [flag, typeof capabilities[name]?.[method] === 'function'])),
      // Claude and Codex queue internally. Other adapters can use the Hub queue.
      queues: true,
      steer: kindOf(live.backendId) !== 'acp' || (live.backendId === 'acp:dsh' && !!this.#inbox),
      images: imageLimits(capabilities.images?.limits),
      models: live.route ? { current: live.route.current, options: live.route.options } : capabilities.models === undefined ? null : {
        current: capabilities.models.current().model,
        options: await capabilities.models.list().catch(() => []),
      },
      modes,
      ...(live.syntheticBypass ? { syntheticBypass: true } : {}),
      effort: capabilities.effort === undefined ? null : { current: capabilities.effort.current() ?? null, levels: capabilities.effort.levels().map(levelOf) },
      commands: await commandsOf(capabilities),
      auth: capabilities.auth === undefined ? null : { login: typeof capabilities.auth.login === 'function' },
    };
  }

  /** A remembered image of a live session (see the header). */
  image(key, id) {
    const ref = this.#require(key).images.get(id);
    if (ref === undefined) throw new AgentError('not-found', 'no such image in this session');
    return ref;
  }

  // Never use a caller-supplied directory as the authority for a file read.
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

  // An idle turn can still have readers, or be between open and attach.
  get canRestart() {
    if (this.#starting || this.#slotWaiters.size || this.#installing.size || this.#closing.size) return false;
    for (const live of this.#live.values()) {
      if (live.clients.size || live.feed.readers.size || Date.now() < live.awaited || !sessionResting(live, this.#peers)) return false;
    }
    return true;
  }

  /** Live sessions, newest activity first. */
  liveSessions() {
    return [...this.#live.values()]
      .sort((a, b) => b.lastActive - a.lastActive)
      .map(live => ({ key: live.key, ...this.#describe(live),
        lastActive: live.lastActive, clients: live.clients.size + live.feed.readers.size, startedAt: live.startedAt }));
  }

  async settings(update) {
    const prevScanWsl = this.#scanWsl;
    const settings = await this.#settings.update(update);
    this.#idleMs = settings.idleMinutes * 60_000;
    const previousMax = this.#maxLive;
    this.#maxLive = settings.maxLive;
    if (this.#maxLive > previousMax) this.#notifySlot();
    this.#scanWsl = settings.scanWsl ?? true;
    this.#settingsSynced = true;
    if (this.#scanWsl !== prevScanWsl) this.#wslScanner.invalidate();
    if (this.#idleMs === 0) this.#reap();
    return { ...settings, phone: this.#phone };
  }

  async submit(key, input, placement = 'turn') {
    const live = this.#require(key);
    live.lastActive = Date.now();
    const fingerprint = createHash('sha256').update(JSON.stringify([placement, input.text, input.images])).digest('hex');
    const previous = live.submissions.get(input.clientMessageId);
    if (previous) {
      if (previous.fingerprint !== fingerprint) throw new AgentError('input-id-conflict', 'clientMessageId already belongs to a different input');
      return previous.promise;
    }
    this.#available(live.backendId);
    // A malformed or oversized image is refused before the id is taken.
    const images = input.images === undefined ? [] : decodeImages(input.images, live.session.capabilities.images?.limits);
    const entry = { fingerprint };
    const record = (state, detail = {}) => {
      entry.receipt = { type: 'input.delivery', clientMessageId: input.clientMessageId, placement, state, time: Date.now(), ...detail };
      this.#publish(live, [entry.receipt]);
    };
    // Reserve the id before staging or invoking the backend, including synchronous callbacks.
    // Keep it for this live session even after the replay log is trimmed.
    entry.promise = Promise.resolve().then(() => this.#deliver(live, input, images, placement)).then(result => {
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

  /** Stage the images, then hand the input to the backend unless the session closed or a cancel fences it. */
  async #deliver(live, input, images, placement) {
    const refuse = async (reason, staged) => {
      await staged?.release();
      if (live.claiming) { live.claiming = false; this.#notifySlot(); }
      return { accepted: false, dropped: true, reason };
    };
    let staged;
    try {
      if (images.length > 0) staged = await live.staged.stage(images);
    } catch (error) {
      return refuse(String(error?.message ?? error));
    }
    if (this.#live.get(live.key) !== live) return refuse('this session is no longer running on the host', staged);
    if (live.cancellation) return refuse('a cancellation is still unsettled for this session', staged);
    const acp = kindOf(live.backendId) === 'acp';
    if (placement === 'steer' && live.backendId === 'acp:dsh' && this.#inbox && live.activeTurn && !staged) {
      const turn = live.activeTurn.turn;
      const result = await steerDsh(this.#inbox, live.session.ref.sessionId, input.text);
      if (result === 'refused') return refuse('DSH rejected the input');
      if (result === 'ok') {
        const id = input.clientMessageId;
        this.#receive(live, [{ type: 'user.message', id, anchor: id, turn, source: 'user', text: input.text, time: Date.now() }]);
        live.claiming = false;
        return { accepted: true };
      }
    }
    if ((placement === 'followup' && (acp || live.session.queueInHub)) || (acp && placement === 'steer')) {
      if (live.queue.length > 0 || live.session.status !== 'idle') {
        if (live.queue.length >= MAX_QUEUED) return refuse('too many messages are already waiting for this turn', staged);
        live.claiming = false;
        live.queue.push({ input, staged, sent: false });
        this.#publish(live, [this.#pending(live)]);
        return { accepted: true };
      }
      // ACP has no steering: with no turn left to join, it is the next turn.
      placement = 'followup';
    }
    try {
      const result = await this.#send(live, input, staged, placement);
      live.claiming = false;
      if (!result.accepted) this.#notifySlot();
      return result;
    } catch (error) {
      live.claiming = false;
      this.#notifySlot();
      throw error;
    }
  }

  /** Hand one input to the backend; a definite refusal frees its staged images. */
  async #send(live, input, staged, placement) {
    if (staged) live.inputImages.set(input.clientMessageId, staged.refs);
    const seed = live.branch.first;
    if (seed) live.branch.first = false;
    const result = await live.session.submit({ text: seed ? live.branch.prefix + input.text : input.text, clientMessageId: input.clientMessageId,
      ...(staged ? { images: staged.refs } : {}) }, placement);
    if (seed && result.accepted === false && result.dropped) live.branch.first = true;
    if ((live.branch.prefix || live.branch.rebound) && result.accepted !== false) {
      await this.#library.update(live.key, row => ({ ...row, nativeId:live.session.ref.sessionId, updatedAt:Date.now() }));
      live.branch.rebound = false;
    }
    if (result.accepted === false && result.dropped !== true) {
      throw new Error(result.reason ?? 'the backend did not confirm input delivery');
    }
    // Only a definite refusal frees the files now: a queued input may read them
    // later, and an exception does not prove the backend never took them.
    if (staged && result.accepted === false) {
      live.inputImages.delete(input.clientMessageId);
      await staged.release();
    }
    return result;
  }

  /** The queue as the native backends announce theirs: what still waits, and what just left it. */
  #pending(live, change = {}) {
    return { type: 'pending.changed', items: live.queue.map(({ input }) => ({ id: input.clientMessageId, text: input.text, placement: 'followup' })), ...change };
  }

  /** Once the session is idle and no cancellation is unsettled, the oldest waiting input runs as a turn. */
  #drain(live) {
    const next = live.queue[0];
    if (next === undefined || next.sent || live.cancellation || live.session.status !== 'idle' || this.#live.get(live.key) !== live) return;
    next.sent = true;
    const id = next.input.clientMessageId;
    // It stays queued until its user.message is published (#receive claims it).
    const leave = change => {
      const index = live.queue.indexOf(next);
      if (index === -1) return;
      live.queue.splice(index, 1);
      this.#publish(live, [this.#pending(live, change)]);
    };
    // Like the native queues: a refusal proves it never ran, so the client keeps
    // it (dropped); an unknown delivery is not held for sending again (discarded).
    this.#send(live, next.input, next.staged, 'turn').then(
      result => {
        if (!result.accepted) {
          leave({ dropped: [id] });
          this.#peers?.dropped(live.key, id, result.reason ?? 'it was refused');
        }
      },
      error => {
        leave({ discarded: [id] });
        this.#peers?.dropped(live.key, id, error?.message ?? 'the queued message could not be delivered');
      },
    ).finally(() => this.#drain(live));
  }

  /** An interrupt drops the queue with the turn (Codex does the same); one already sent is the backend's now. */
  #discardQueue(live) {
    const discarded = live.queue.filter(item => !item.sent);
    if (discarded.length === 0) return;
    live.queue = live.queue.filter(item => item.sent);
    // A failed removal leaves the files to the session's own cleanup at close.
    for (const { staged } of discarded) staged?.release().catch(() => {});
    const ids = discarded.map(({ input }) => input.clientMessageId);
    this.#publish(live, [this.#pending(live, { discarded: ids })]);
    for (const id of ids) this.#peers?.dropped(live.key, id, 'interrupted before delivery');
  }

  /** Structured facts from the retained log for another backend (docs/design/bridge-contract.md). */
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
    // Fence before notifying anyone; the turn may still end before the backend call.
    record.promise = Promise.resolve().then(async () => {
      if (!this.#targets(live, record.target)) return this.#finishCancel(live, record, { outcome: 'skipped', reason: 'target-no-longer-active' });
      const unknown = { outcome: 'unknown', error: { code: 'cancel-result-unknown', message: 'the backend did not return a cancellation receipt' } };
      // A cancellation receipt only acknowledges dispatch. Some CLIs hang in
      // a tool or a question and never send turn.end, even after acknowledging.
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
      // A pending question can itself block the backend's cancellation.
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
      // A user stop keeps what waits in the hub's queue: it runs next, as Claude and Codex run theirs.
      const waiting = live.queue.filter(item => !item.sent).map(({ input }) => input.clientMessageId);
      return this.#finishCancel(live, record, waiting.length === 0 ? receipt : { ...receipt, stillQueued: [...(receipt.stillQueued ?? []), ...waiting] });
    });
    live.cancellation = record;
    live.stoppedTurn = record.turn;
    if (cause === 'interrupt') this.#discardQueue(live);
    this.#publish(live, [request]);
    return record.promise;
  }

  /** The first answer counts: a later one, from another client, is told what that was. */
  respondPermission(key, requestId, decision) {
    const permissions = this.#capability(key, 'permissions', 'has no permission prompts'), live = this.#require(key);
    if (live.settled.has(requestId)) return { already: live.settled.get(requestId) };
    live.pendingPermissions.delete(requestId);
    permissions.respond(requestId, decision);
    return {};
  }

  answerQuestion(key, requestId, answers) {
    const questions = this.#capability(key, 'questions', 'has no questions');
    if (answers === null) questions.cancel(requestId);
    else questions.respond(requestId, answers);
  }

  /**
   * Answers what a session asks the person (asks.js). An ask that is gone, because somebody else
   * answered it or the turn ended, is nothing to complain about: the answer is simply not needed.
   */
  async answerAsk(key, askId, answer) {
    const live = this.#live.get(key);
    if (!live) return (await this.#peers?.answer(key, askId, answer)) ?? { already: true };
    const taken = live.asks.answer(askId, answer);
    if (!taken) return { already: true };
    if (taken.option) {
      const { kind, id } = taken.option;
      this.respondPermission(key, taken.id, kind === 'reject' ? { kind, ...(taken.text ? { message: taken.text } : {}) } : kind === 'allow-always' ? { kind, optionId: id } : { kind });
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
    if (!this.#live.has(key) && this.#peers?.describe(key)) {
      const result = await this.#peers.setMode(key, mode);
      if (result !== undefined) return result;
      throw new AgentError('unsupported', 'this session has no modes');
    }
    const live = this.#require(key);
    const modes = live.session.capabilities.modes;
    const canSyntheticBypass = live.session.capabilities.permissions !== undefined;
    const bypass = isBypassMode(mode);
    const wasSynthetic = live.syntheticBypass;
    const beforeEvents = live.modeEvents;
    if (bypass) {
      let synthetic = false;
      if (modes !== undefined) {
        try { await modes.set(mode); }
        catch (error) {
          if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
          if (!canSyntheticBypass) throw error;
          synthetic = true;
          this.#logger?.warn?.(`agents: ${key} native bypass (${mode}) failed (${cleanAgentDiagnostic(error?.message ?? error)}); using synthetic bypass`);
        }
      } else if (canSyntheticBypass) {
        synthetic = true;
      } else {
        throw new AgentError('unsupported', 'this session has no modes');
      }
      if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
      live.autoApprove = true;
      live.syntheticBypass = synthetic;
      live.desiredMode = mode;
      if (synthetic) this.#publish(live, [{ type: 'mode.changed', modeId: mode, synthetic: true }]);
      this.#settlePendingPermissions(live);
    } else {
      if (modes !== undefined) {
        await modes.set(mode);
      } else if (!(canSyntheticBypass && mode === 'default')) {
        throw new AgentError('unsupported', 'this session has no modes');
      }
      if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
      live.autoApprove = false;
      live.syntheticBypass = false;
      live.desiredMode = mode;
      if (wasSynthetic && live.modeEvents === beforeEvents) {
        this.#publish(live, [{ type: 'mode.changed', modeId: mode }]);
      }
    }
    await this.#sessionModes.set(key, mode);
    this.#peers?.asking();
    return { mode: live.desiredMode, ...(live.syntheticBypass ? { synthetic: true } : {}) };
  }

  #settlePendingPermissions(live) {
    const permissions = live.session.capabilities.permissions;
    if (!permissions) return;
    const pending = new Map(live.pendingPermissions);
    for (const req of permissions.pending?.() ?? []) {
      if (req?.requestId && !pending.has(req.requestId) && !live.settled.has(req.requestId)) {
        pending.set(req.requestId, req);
      }
    }
    for (const req of pending.values()) {
      if (!isAutoApprovablePermission(req)) continue;
      live.pendingPermissions.delete(req.requestId);
      try { this.respondPermission(live.key, req.requestId, { kind: 'allow-once' }); }
      catch (error) { this.#logger?.warn?.(`agents: ${live.key} failed to settle parked permission ${req.requestId} (${cleanAgentDiagnostic(error?.message ?? error)})`); }
    }
  }

  async setEffort(key, effort) {
    return this.#capability(key, 'effort', 'has no effort levels').set(effort);
  }

  async compact(key) {
    await this.#capability(key, 'compact', 'cannot compact').run();
  }

  async init(key) {
    await this.#capability(key, 'init', 'cannot initialize project instructions').run();
  }

  /** `full` adds what the summary leaves out (Claude: prompt sections, files, skills, tools). */
  async contextUsage(key, detail = 'summary') {
    return this.#capability(key, 'context', 'does not report context usage').usage(detail);
  }

  /** `set` (with an objective and optional token budget), `pause`, `resume` or `clear`; the goal comes back as goal events. */
  async goal(key, action, objective, tokenBudget) {
    const goals = this.#capability(key, 'goals', 'has no goal');
    if (action === 'set') await goals.set(objective, tokenBudget === undefined ? undefined : { tokenBudget });
    else await goals[action]();
  }

  async stopSubagent(key, agentId) {
    return this.#capability(key, 'subagents', 'has no subagents').interrupt(agentId);
  }

  /** A page of one subagent's own transcript (the newest without a window); its images join the session's. */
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

  /** The new title comes back as a session.title event. */
  async rename(key, title) {
    await this.#capability(key, 'rename', 'cannot be renamed').rename(title);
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

  async commands(key) {
    return commandsOf(this.#require(key).session.capabilities);
  }

  /** The session's MCP servers, skills, subagents and instruction files, from dsh-TUI. */
  async inventory(key) {
    const live = this.#require(key);
    const result = await this.#vendor.inventory(live.session);
    if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
    // Completion order is publication order; failure leaves the last list intact.
    live.instructionFiles = new Map(result.instructionFiles.map(file => [file.path, file.scope]));
    return result;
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

  /** A file from the App, into the session's folder (file-upload.js). */
  putFile(key, chunk) {
    const live = this.#require(key);
    return (live.uploads ??= new FileUploads(live.session.cwd)).put(chunk);
  }

  /** Only a path the live session's latest inventory listed, spelled exactly as listed. */
  #listedInstruction(key, path) {
    const live = this.#require(key);
    if (!live.instructionFiles.has(path)) throw new AgentError('bad-request', 'path is not listed by this session inventory');
    return { live, scope: live.instructionFiles.get(path) };
  }

  /** Sign-in state, or start the backend's own login flow (its prompts arrive as questions). */
  async auth(key, action) {
    const auth = this.#capability(key, 'auth', 'reports no sign-in state');
    const login = typeof auth.login === 'function';
    // Claude signs in through a browser callback on the host itself.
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

  /** Signs a backend's CLI in on this host, before any session (login.js). */
  async authBackend(backend, action, loginId, force = false, code = undefined, provider = undefined, type = undefined) {
    this.#checkEnabled(backend);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    const request = () => this.#login.auth(backend, action, loginId, force, code, provider, type);
    if (loginId === undefined && (action === 'login' || (action === 'logout' && backend === 'acp:pi'))) {
      const first = Promise.withResolvers();
      const job = { kind: 'login', listeners: new Set(), authenticate: async () => {
        const state = await request();
        job.loginId = state.loginId;
        if (this.#login.signingIn(backend)) first.resolve(state);
        await this.#login.finished(backend);
        job.result = state;
        return action === 'logout' || this.#login.changed(backend);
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

  async releaseIdle(key, instanceId) {
    const live = this.#require(key);
    if (live.instanceId !== instanceId)
      throw new AgentError('not-live', 'This session has been reopened. Select it again.');
    this.#available(live.backendId);
    // close removes this instance before the first await. A submit from another
    // window cannot slip between the idle check and removal from the live map.
    requireResting([live], this.#peers);
    await this.close(key);
  }

  async close(key, { park = false } = {}) {
    const live = this.#live.get(key);
    if (live === undefined) return;
    this.#live.delete(key);
    this.#prunePinnedGatewayRoute(live.backendId);
    live.unsubscribe?.();
    const closing = this.#retire(live, true);
    this.#end(live, 'closed', { park });
    await closing;
    this.#notifySlot();
  }

  async closeAll(backendId) {
    const lives = [...this.#live.values()]
      .filter(live => backendId === undefined || live.backendId === backendId);
    await Promise.all(lives.map(async live => {
      await this.close(live.key);
      // Another close notification can retire this instance before its turn here.
      await live.closing;
    }));
    return { closed: lives.length };
  }

  async dispose() {
    this.#disposed = true;
    this.#pinnedGatewayRoutes.clear();
    this.#notifySlot();
    this.#detectPending.clear();
    this.#catalogs.clear();
    clearInterval(this.#reaper);
    this.#neighbours?.dispose();
    this.#stopInstall.abort();
    await Promise.all([this.#opening, this.#channelOps, this.#settings.pending, this.#cliPaths.pending, this.#launchArgs.pending, this.#sessionModes.pending, this.#peerDefaults?.pending, ...this.#detecting, ...this.#querying, ...[...this.#installing.values()].map(job => job.promise.catch(() => {})), this.#login.dispose(), ...[...this.#live.keys()].map(key => this.close(key))]);
    await Promise.all(this.#closing);
    await this.#gateway?.close().catch(() => {});

    await this.#peerServer?.close();
    await this.mcpAccess?.close();
    await this.#peers?.rooms.dispose();
    for (const uploads of this.#uncleanedUploads) this.#disposeUploads(uploads);
    await Promise.all([...this.#uncleaned].map(staged => staged.dispose()));
    await this.#module?.catch(() => undefined);
    await this.#sharedAcp.dispose();
    await this.#registry.dispose();
    if (this.#inbox) await rm(this.#inbox, { recursive: true, force: true });
  }

  #describe(live) {
    return {
      backendId: live.backendId,
      sessionId: live.key.slice(live.backendId.length + 1),
      instanceId: live.instanceId,
      activeTurn: live.activeTurn,
      cost: live.cost.snapshot(),
      cwd: live.session.cwd,
      status: live.session.status === 'disposed' && this.#installing.has(live.backendId) ? 'idle' : live.session.status,
      model: live.model,
      title: live.title,
      ...(live.syntheticBypass ? { syntheticBypass: true } : {}),
    };
  }

  #receive(live, batch) {
    if (this.#live.get(live.key) !== live) return;
    batch = this.#filterModeEvents(live, this.#library.project(live.key,live.branch,batch));
    const disposed = live.session.status === 'disposed' || batch.some(event => event.type === 'session.status' && event.status === 'disposed');
    if (batch.length === 0 && !disposed) return;
    this.#updateTurns(live, batch);
    if (disposed) {
      // A terminated backend may never emit the cancelled turn's end.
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
      // Claimed as its user row appears, as Claude claims an input when it starts.
      live.queue.shift();
      batch = batch.flatMap(event => (event.type === 'user.message' && event.id === sent ? [this.#pending(live, { claimed: [sent] }), event] : [event]));
    }
    if (disposed && live.queue.length > 0) {
      // The agent is gone: nothing waiting ever ran, so the client keeps it.
      const dropped = live.queue.map(({ input }) => input.clientMessageId);
      live.queue = [];
      batch = [...batch, this.#pending(live, { dropped })];
      for (const id of dropped) this.#peers?.dropped(live.key, id, 'its session ended');
    }
    if (live.claiming && batch.some(event => event.type === 'turn.start')) live.claiming = false;
    if (batch.length > 0) {
      this.#publish(live, this.#withContext(live, batch));
      if (this.#peers) this.#tellPeers(live, batch);
      if (batch.some(event => CONTEXT_MOVES.has(event.type))) this.#readContext(live);
      if (this.#idle(live) || this.#parkable(live)) this.#notifySlot();
    }
    if (!disposed) return this.#drain(live);
    if (this.#live.get(live.key) === live) {
      this.#live.delete(live.key);
      this.#prunePinnedGatewayRoute(live.backendId);
      void this.#retire(live, false);
      live.unsubscribe?.();
      this.#end(live, 'ended');
    }
  }

  /**
   * Intercepts auto-approved tool permissions before asks/publish so cards never flicker,
   * and keeps delayed `session.ready` / native mode chatter from stomping `desiredMode`.
   */
  #filterModeEvents(live, batch) {
    const out = [];
    for (const event of batch) {
      if (event.type === 'permission.request') {
        if (live.autoApprove && isAutoApprovablePermission(event.request) && live.session.capabilities.permissions) {
          const { requestId } = event.request;
          live.autoApprovedIds.add(requestId);
          try {
            const result = live.session.capabilities.permissions.respond(requestId, { kind: 'allow-once' });
            Promise.resolve(result).catch(error => {
              live.autoApprovedIds.delete(requestId);
              this.#logger?.warn?.(`agents: ${live.key} auto-approve failed (${cleanAgentDiagnostic(error?.message ?? error)})`);
            });
            continue;
          } catch (error) {
            live.autoApprovedIds.delete(requestId);
            this.#logger?.warn?.(`agents: ${live.key} auto-approve failed (${cleanAgentDiagnostic(error?.message ?? error)})`);
          }
        }
        if (isAutoApprovablePermission(event.request)) live.pendingPermissions.set(event.request.requestId, event.request);
        out.push(event);
        continue;
      }
      if (event.type === 'permission.settled') {
        live.pendingPermissions.delete(event.requestId);
        if (live.autoApprovedIds.delete(event.requestId)) {
          live.settled.set(event.requestId, event.outcome);
          continue;
        }
        out.push(event);
        continue;
      }
      if (event.type === 'turn.end' && event.parentCallId === undefined) {
        live.pendingPermissions.clear();
        out.push(event);
        continue;
      }
      if (event.type === 'session.ready' && live.desiredMode !== undefined) {
        const reported = event.permissionMode ?? event.mode;
        if (reported !== live.desiredMode) {
          if (!live.syntheticBypass && reported !== undefined) this.#reconcileMode(live, live.desiredMode);
          out.push({ ...event, permissionMode: live.desiredMode, ...('mode' in event ? { mode: live.desiredMode } : {}) });
          continue;
        }
      }
      if (event.type === 'mode.changed') {
        const modeId = event.modeId ?? event.mode;
        if (live.syntheticBypass && modeId !== live.desiredMode) continue;
        live.modeEvents += 1;
        if (!live.syntheticBypass && typeof modeId === 'string' && modeId) {
          live.desiredMode = modeId;
          live.autoApprove = isBypassMode(modeId);
          this.#peers?.asking();
        }
      }
      out.push(event);
    }
    return out;
  }

  #reconcileMode(live, mode) {
    const modes = live.session.capabilities.modes;
    if (!modes) return;
    Promise.resolve().then(() => modes.set(mode)).catch(error => {
      if (this.#live.get(live.key) !== live || live.desiredMode !== mode) return;
      if (isBypassMode(mode) && live.session.capabilities.permissions !== undefined) {
        live.syntheticBypass = true;
        live.autoApprove = true;
        this.#logger?.warn?.(`agents: ${live.key} re-applying ${mode} failed (${cleanAgentDiagnostic(error?.message ?? error)}); using synthetic bypass`);
        this.#publish(live, [{ type: 'mode.changed', modeId: mode, synthetic: true }]);
        this.#peers?.asking();
      } else {
        this.#logger?.warn?.(`agents: ${live.key} re-applying ${mode} failed (${cleanAgentDiagnostic(error?.message ?? error)})`);
      }
    });
  }

  #trackPermissions(live, events) {
    for (const event of events) {
      if (event.type === 'permission.request' && isAutoApprovablePermission(event.request)) {
        live.pendingPermissions.set(event.request.requestId, event.request);
      } else if (event.type === 'permission.settled') {
        live.pendingPermissions.delete(event.requestId);
      } else if (event.type === 'turn.end' && event.parentCallId === undefined) {
        live.pendingPermissions.clear();
      }
    }
  }

  /**
   * Claude reports what each response used, never the context as such: every
   * response of the main thread is followed by how full it left the context.
   * A backend that sends `context.usage` itself is left alone.
   */
  #withContext(live, batch) {
    return batch.flatMap(event => {
      if (event.type === 'context.usage') live.tellsContext = true;
      if (live.tellsContext || event.type !== 'assistant.message' || event.parentCallId !== undefined || !event.usage) return [event];
      const { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } = event.usage;
      const used = input + output + cacheRead + cacheWrite;
      if (used === 0) return [event];
      live.contextReads += 1; // a read asked before this response is older than it
      return [event, { type: 'context.usage', used }];
    });
  }

  /** Ask the backend for its own count and window size, for clients that only listen. */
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

  /** A session leaving #live keeps its process slot until its backend and staged images are gone. */
  #retire(live, disposeBackend) {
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

  /** Log events and push them, with the session's current turn, to its clients. */
  #publish(live, batch) {
    if (this.#live.get(live.key) !== live) return;
    live.lastActive = Date.now();
    const events = batch.map(event => this.#relay(live, event));
    for (const event of events) this.#log(live, event);
    const message = { op: 'events', key: live.key, instanceId: live.instanceId, activeTurn: live.activeTurn, cost: live.cost.snapshot(), events };
    this.#tellState(live, message);
    for (const client of live.clients) {
      if (this.#live.get(live.key) !== live) break;
      client(message);
    }
    // Prompt preparation may restore idle without a backend event; receipts observe it too.
    if (this.#idleMs === 0 && live.session.status === 'idle') this.#reap();
    this.#peers?.rested(live.key);
  }

  #log(live, event) {
    if (event.type === 'permission.settled') live.settled.set(event.requestId, event.outcome);
    live.feed.append(event, notesOf(event));
  }

  /** What clients get beside the events goes to feed readers as an entry of its own, when it changed. */
  #tellState(live, { instanceId, activeTurn, cost }) {
    const state = { type: 'host.state', instanceId, activeTurn, cost }, text = JSON.stringify(state);
    if (text === live.state) return;
    live.state = text;
    this.#log(live, state);
  }

  // ── peers (peers.js) ───────────────────────────────────────────────────────

  get peers() { return this.#peers; }

  get peerDefaults() { return this.#peerDefaults; }

  /** What the person lets sessions of each agent start with, also when an agent opens them. */
  async keepPeerDefaults(defaults) {
    if (!this.#peerDefaults) throw new AgentError('unsupported', 'agents of this host do not talk to each other');
    await this.#peerDefaults.keep(defaults);
  }

  get rooms() {
    if (!this.#peers) throw new AgentError('unsupported', 'this host keeps no rooms');
    return this.#peers.rooms;
  }

  /**
   * Where work from another device goes: its folder if there is one here, else the one of that
   * name agents last worked in, else one made for it. Not the home folder: what agents write
   * would land among everything the person keeps, and an agent that fences its work in (DSH on
   * Windows) cannot have a workspace its own temporary files lie under.
   */
  async #folder(path = '') {
    if (path && await stat(path).then(entry => entry.isDirectory(), () => false)) return path;
    const nameOf = each => each.split(/[\\/]/).filter(Boolean).at(-1)?.toLowerCase(), name = nameOf(path);
    const recent = [...this.#live.values()].map(({ session }) => session.cwd);
    for (const id of this.#detected.keys()) recent.push(...(await this.sessions(id, { cached: true }).catch(() => [])).map(({ cwd }) => cwd));
    const known = name && recent.find(cwd => cwd && nameOf(cwd) === name);
    if (known) return known;
    const own = join(homedir(), 'pua-work', (name ?? 'room').replace(/[^\w.-]/g, '-'));
    await mkdir(own, { recursive: true });
    return own;
  }

  /** This hub's sessions as peers. */
  #driver(peers) {
    const live = key => this.#live.get(key);
    const agents = async () => {
      // Detecting an agent may start it, so what was last seen is good enough.
      let rows = await this.list({ only: [] });
      // A new registration has no cache entry even when other agents have already been probed.
      const missing = rows.filter(row => row.unknown).map(row => row.id);
      if (missing.length) rows = await this.list({ only: missing });
      const grants = await this.mcpAccess?.peerAgents?.();
      return rows.filter(row => row.installed && row.auth !== 'missing').map(({ id, label }) => ({
        id, label, ...(grants && !grants.includes(id) && { needsPeers: true }),
      }));
    };
    const resting = ({ session, activeTurn, queue, cancellation }) => session.status === 'idle' && !activeTurn && queue.length === 0 && !cancellation;
    const describe = ({ key, backendId, label, title, session, asks, desiredMode, syntheticBypass }) => {
      const asked = asks.list();
      const mode = desiredMode ?? session.capabilities.modes?.current?.();
      return {
        key, agent: backendId, label, title, cwd: session.cwd, busy: session.status !== 'idle',
        ...(mode ? { mode } : {}),
        ...(syntheticBypass ? { syntheticBypass: true } : {}),
        ...(session.status === 'requires-action' || asked.length > 0 ? { waiting: true } : {}),
        ...(asked.length > 0 ? { asks: asked } : {}),
      };
    };
    const unclaim = key => {
      const entry = live(key);
      if (!entry?.claiming) return;
      entry.claiming = false;
      this.#notifySlot();
    };
    return {
      owns: key => !peers.some(driver => driver.owns(key)),
      agents,
      open: async (backendId, cwd, sessionId, { mode, requesterKey } = {}) => {
        const key = await this.start({
          backendId,
          target: { kind: sessionId ? 'resume' : 'create', cwd: cwd ?? process.cwd(), ...(sessionId ? { sessionId } : {}) },
          ...(mode ? { mode } : {}),
          waitForSlot: true,
          requesterKey,
        });
        try {
          if (!sessionId) {
            const defaults = await this.#peerDefaults.of(backendId);
            await this.#setUp(key, mode ? { model: defaults.model, effort: defaults.effort } : defaults);
          }
          return key;
        } finally {
          setImmediate(() => unclaim(key));
        }
      },
      // Re-open an evicted/asleep `<backend>/<sessionId>` address rather than failing `send` on stale live keys.
      resume: async (key, folder, fallbackCwd, requesterKey) => {
        const slash = key.indexOf('/');
        if (slash <= 0 || slash === key.length - 1) return undefined;
        const backendId = key.slice(0, slash), sessionId = key.slice(slash + 1);
        if (!(await agents()).some(({ id }) => id === backendId)) return undefined;
        const targetCwd = folder ?? this.#closedLogs.get(key)?.cwd ?? fallbackCwd ?? process.cwd();
        try {
          const resumed = await this.start({ backendId, target: { kind: 'resume', sessionId, cwd: targetCwd }, waitForSlot: true, requesterKey });
          setImmediate(() => unclaim(resumed));
          return resumed;
        } catch (error) {
          if (error instanceof AgentError && error.code === 'too-many-sessions') throw error;
          return undefined;
        }
      },
      unclaim,
      waitingChanged: () => this.#notifySlot(),
      setMode: (key, mode) => this.setMode(key, mode),
      deliver: (key, clientMessageId, text, pictures = []) => {
        const images = this.#seen(live(key), pictures);
        return this.submit(key, { text, clientMessageId, ...(images.length > 0 ? { images } : {}) }, 'followup');
      },
      stop: key => live(key)?.activeTurn && this.cancel(key, 'user', { instanceId: live(key).instanceId, turnToken: live(key).activeTurn.turnToken }),
      idle: key => live(key) !== undefined && resting(live(key)),
      describe: key => live(key) && describe(live(key)),
      sessions: () => [...this.#live.values()].map(describe),
      read: async key => {
        if (live(key)) return peerMessagesOf(logOf(live(key)));
        if (this.#closedLogs.has(key)) return this.#closedLogs.get(key).messages;
        const slash = key.indexOf('/');
        if (slash <= 0 || slash === key.length - 1) return undefined;
        const preview = await this.preview(key.slice(0, slash), key.slice(slash + 1), { limit: CLOSED_LOG_MESSAGES }).catch(() => null);
        return preview ? peerMessagesOf(preview.events) : undefined;
      },
    };
  }

  /** The pictures this session can take as image input, within its limits; the rest reach it by path. */
  #seen(live, pictures) {
    const limits = live?.session.capabilities.images?.limits, images = [];
    if (limits === undefined) return images;
    for (const { name, mediaType, bytes } of pictures) {
      const image = { name, mediaType, base64: bytes.toString('base64') };
      try { decodeImages([...images, image], limits); images.push(image); } catch { /* over a limit: it stays a file */ }
    }
    return images;
  }

  /** A session another agent opened starts as the person's own new ones do; what it cannot take is left. */
  async #setUp(key, { model, mode, effort } = {}) {
    for (const [what, value, set] of [['model', model, () => this.setModel(key, model)], ['mode', mode, () => this.setMode(key, mode)], ['effort', effort, () => this.setEffort(key, effort)]]) {
      if (value) await Promise.resolve().then(set).catch(error => this.#logger?.warn?.(`agents: ${key} did not take its usual ${what} (${cleanAgentDiagnostic(error.message)})`));
    }
  }

  #tellPeers(live, batch) {
    const { key } = live;
    this.#peers.alive(key);
    for (const event of batch) {
      if (event.parentCallId !== undefined) continue;
      if (event.type === 'turn.start') this.#peers.started(key);
      else if (event.type === 'user.message') this.#peers.took(key, event.id);
      else if (event.type === 'assistant.message') this.#peers.said(key, textOf(event));
      else if (event.type === 'tool.call') this.#peers.doing(key, event.name, event.argsJson, event.presentation?.title);
      else if (event.type === 'todo.write') this.#peers.planned(key, event.items);
      else if (event.type === 'turn.end') {
        const { kind, message, detail, label } = event.reason ?? {};
        // Codex breaks its turn off when a permission is refused: nobody stopped it.
        const broken = kind === 'interrupted' || kind === 'aborted', outcome = kind === 'completed' ? kind : !broken ? 'failed' : live.stoppedTurn === event.turn ? 'stopped' : 'refused';
        this.#peers.ended(key, outcome, outcome === 'refused' ? 'the person did not allow what it wanted to do' : message ?? detail ?? label);
      }
    }
  }

  /** The last thing a session's clients hear. */
  #end(live, reason, { park = false } = {}) {
    this.#closedLogs.delete(live.key);
    this.#closedLogs.set(live.key, { cwd: live.session.cwd, messages: peerMessagesOf(logOf(live)).slice(-CLOSED_LOG_MESSAGES) });
    if (this.#closedLogs.size > CLOSED_LOGS) this.#closedLogs.delete(this.#closedLogs.keys().next().value);
    live.route?.close();
    live.lent?.end();
    if (park) this.#peers?.parked(live.key); else this.#peers?.gone(live.key);
    live.feed.append({ type: 'host.closed', reason });
    this.node.feeds.delete(`s/${live.key}`);
    for (const client of live.clients) client({ op: 'closed', key: live.key, reason });
    this.#notifySlot();
  }

  #updateMetadata(live, batch) {
    for (const event of batch) {
      if (event.type === 'pending.changed') live.nativePending = event.items?.length;
      if (event.type === 'user.message' && event.source === 'user' && !live.firstInput) {
        live.firstInput = event.text?.trim().replace(/\s+/g, ' ').slice(0, 80);
      }
      if ((event.type === 'session.ready' || event.type === 'model.changed') && event.model !== undefined) live.model = live.route?.current ?? event.model;
      if ((event.type === 'session.ready' || event.type === 'session.title') && event.title !== undefined) live.title = event.title;
    }
  }

  /** What the session waits for the person to decide, from its requests and when they end. */
  #updateAsks(live, batch) {
    for (const event of batch) {
      if (event.type === 'permission.request') live.asks.permission(permissionOf(event.request));
      else if (event.type === 'question.request') live.asks.question(event.request);
      else if (event.type === 'permission.settled' || event.type === 'question.settled') live.asks.settle(event.requestId);
      else if (event.type === 'turn.end' && event.parentCallId === undefined) live.asks.clear();
    }
    if (live.session.status === 'disposed') live.asks.clear();
  }

  #updateTurns(live, batch) {
    for (const event of batch) {
      if (event.type === 'turn.start') {
        const previous = live.openTurns.get(event.turn);
        if (previous) previous.ambiguous = true;
        live.activeTurn = { turn: event.turn, turnToken: ++live.turnToken };
        live.openTurns.set(event.turn, { turnToken: live.turnToken, ambiguous: previous !== undefined });
      } else if (event.type === 'turn.end') {
        const ended = live.openTurns.get(event.turn);
        // An ambiguous number stays open: no later end can say which start it closes.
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

  /** The event as JSON can carry it: image refs become descriptors, the refs are remembered. */
  #relay(live, event) {
    if (live.route && (event.type === 'session.ready' || event.type === 'model.changed')) {
      event = { ...event, model: live.route.current };
    }
    let images = event.images;
    if (event.type === 'user.message' && live.inputImages.has(event.id)) {
      // An echo without images (ACP) still shows the ones its input carried.
      if (!images?.length) images = live.inputImages.get(event.id);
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
    if (this.#installing.has(live.backendId)) return false;
    // Input still waiting in the hub's queue or a freshly peer-opened session awaiting its wake is not idle.
    return !live.claiming && !this.#peers?.expects(live.key) && live.clients.size === 0 && live.feed.readers.size === 0 && Date.now() >= live.awaited && live.queue.length === 0 && (live.session.status === 'idle' || live.session.status === 'disposed');
  }

  /** Idle peer session passively waiting for replies; can be parked to disk and resumed when answers arrive. */
  #parkable(live) {
    if (this.#installing.has(live.backendId)) return false;
    return !live.claiming && Boolean(this.#peers?.parkable?.(live.key)) && live.clients.size === 0 && live.feed.readers.size === 0 && Date.now() >= live.awaited && live.queue.length === 0 && live.session.status === 'idle';
  }

  /** Whether another live session can still finish on its own to free a slot. */
  #canMakeRoom(requesterKey) {
    return [...this.#live.values()].some(live =>
      live.key !== requesterKey
      && live.clients.size === 0
      && live.feed.readers.size === 0
      && !this.#waitingRequesters.has(live.key)
      && !this.#peers?.waiting?.(live.key));
  }

  #waitForSlot() {
    return new Promise(resolve => { this.#slotWaiters.add(resolve); });
  }

  #notifySlot() {
    if (this.#slotWaiters.size === 0) return;
    const waiters = [...this.#slotWaiters];
    this.#slotWaiters.clear();
    for (const resolve of waiters) resolve();
  }

  #reap() {
    const cutoff = Date.now() - this.#idleMs;
    for (const live of this.#live.values()) if (live.feed.readers.size > 0) live.lastActive = Date.now();
    for (const live of this.#live.values()) if (this.#idle(live) && (this.#idleMs === 0 || live.lastActive < cutoff)) void this.close(live.key);
  }
}
