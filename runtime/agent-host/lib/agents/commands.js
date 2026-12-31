import { homedir } from 'node:os';
import { isAbsolute, join } from 'node:path';
import { workspaceFiles } from './workspace.js';
import { BadAnswer } from './asks.js';
import { AgentError } from './hub.js';

const MAX_MESSAGE = 4 * 1024 * 1024;
const TARGET_KINDS = new Set(['create', 'resume']);
const PLACEMENTS = new Set(['turn', 'steer', 'followup', 'now']);
const DECISIONS = new Set(['allow-once', 'allow-always', 'reject']);
const GOAL_ACTIONS = new Set(['get', 'set', 'replace', 'pause', 'resume', 'clear', 'cancel', 'next']);
const CONTEXT_DETAILS = new Set(['summary', 'full']);
export const agentString = (value, max = 4096) => (typeof value === 'string' && value.length <= max ? value : undefined);
const str = agentString;
const bad = message => new AgentError('bad-request', message);

const folderOf = cwd => (cwd === '~' ? homedir() : cwd?.startsWith('~/') ? join(homedir(), cwd.slice(2)) : cwd);

function targetOf(raw) {
  if (!raw || !TARGET_KINDS.has(raw.kind)) throw bad('target.kind must be create or resume');
  if (raw.kind === 'create') {
    const dirs = raw.additionalDirectories;
    if (dirs !== undefined && (!Array.isArray(dirs) || !dirs.every(value => typeof value === 'string' && isAbsolute(value) && !value.includes('\0'))))
      throw bad('Additional directories must be absolute paths on this host');
    return { kind: 'create', cwd: folderOf(str(raw.cwd)) || homedir(), ...(dirs?.length && { additionalDirectories: dirs }) };
  }
  const sessionId = str(raw.sessionId, 512);
  if (!sessionId) throw bad('target.sessionId is required');
  const cwd = folderOf(str(raw.cwd));
  return { kind: 'resume', sessionId, ...(cwd ? { cwd } : {}) };
}

function decisionOf(raw) {
  if (!raw || !DECISIONS.has(raw.kind)) throw bad('decision.kind must be allow-once, allow-always or reject');
  return {
    kind: raw.kind,
    ...(str(raw.optionId, 512) && { optionId: raw.optionId }),
    ...(raw.kind === 'reject' && str(raw.message) && { message: raw.message }),
  };
}

function taskIdOf(message) {
  const taskId = str(message.taskId, 512);
  if (!taskId) throw bad('taskId is required');
  return taskId;
}

function agentIdOf(message) {
  const agentId = str(message.agentId, 512);
  if (!agentId) throw bad('agentId is required');
  return agentId;
}

function serverOf(message) {
  const server = str(message.server, 512);
  if (!server) throw bad('server is required');
  return server;
}

function windowOf(raw) {
  if (raw === undefined) return undefined;
  const { count, skipFromStart, sourceCursor } = raw ?? {};
  if (!Number.isSafeInteger(count) || count < 1 || !Number.isSafeInteger(skipFromStart) || skipFromStart < 0) {
    throw bad('window needs a positive integer count and a non-negative integer skipFromStart');
  }
  if (sourceCursor !== undefined && !str(sourceCursor)) throw bad('window.sourceCursor must be a string');
  return { count, skipFromStart, ...(sourceCursor === undefined ? {} : { sourceCursor }) };
}

function fitting(message, result, code, what) {
  if (Buffer.byteLength(JSON.stringify({ id: message.id, ok: true, result })) > MAX_MESSAGE) throw new AgentError(code, `${what} exceeds the channel message limit`);
  return result;
}

function cancelTargetOf(raw) {
  if (raw === undefined || raw === null) return undefined;
  const instanceId = str(raw.instanceId, 128);
  if (!instanceId || !Number.isSafeInteger(raw.turnToken) || raw.turnToken < 1) throw bad('target needs instanceId and a positive integer turnToken');
  return { instanceId, turnToken: raw.turnToken };
}

function channelIdOf(message, optional = false) {
  if (optional && message.channelId === undefined) return undefined;
  const id = str(message.channelId, 128);
  if (!id) throw bad('channelId is required');
  return id;
}

export async function agentSnapshot(hub, key, deferCatalog) {
  const attach = await hub.prepareAttachment(key, true, deferCatalog);
  const { detach, ...view } = attach(() => {});
  detach();
  return view;
}

export function createAgentCommands(hub, {
  signal,
  attach = (key, defer) => agentSnapshot(hub, key, defer),
  push = () => {},
  catalog = async (backend, { cwd, locale }) => ({ sessions: await hub.sessions(backend, { cwd, locale }) }),
} = {}) {
  return {
    network(message) { return hub.network(message); },
    'host-name'({ name }) { return hub.state.name.rename(name); },
    preferences(message) {
      return hub.state.preferences(message.changes);
    },
    async 'hive-status'() { return hub.hive.snapshot(); },
    async 'ask-answer'(message) {
      const key = str(message.key, 1024), ask = str(message.ask, 1024), option = str(message.option, 512), text = str(message.text, 100_000);
      if (!key || !ask) throw bad('key and ask are required');
      try { return await hub.answerAsk(key, ask, { option, text }); } catch (error) { throw error instanceof BadAnswer ? bad(error.message) : error; }
    },
    async 'custom-agents'() {
      return { agents: await hub.customAgents() };
    },
    async 'custom-agent-add'(message) {
      return hub.addCustomAgent(message.agent);
    },
    async 'custom-agent-remove'(message) {
      await hub.removeCustomAgent(str(message.backend, 128) ?? '');
      return {};
    },
    async 'api-keys'(message) {
      return hub.apiKeys(str(message.backend, 128) ?? '');
    },
    async 'api-key-save'(message) {
      const { name, baseUrl, key, model, api } = message;
      return hub.saveApiKey(str(message.backend, 128) ?? '', { name, baseUrl, key, model, api });
    },
    async 'api-key-use'(message) {
      const keyId = message.keyId === null ? null : str(message.keyId, 128);
      if (keyId === undefined) throw bad('keyId must be a key id or null');
      return hub.useApiKey(str(message.backend, 128) ?? '', keyId);
    },
    async 'api-key-remove'(message) {
      return hub.removeApiKey(str(message.backend, 128) ?? '', str(message.keyId, 128) ?? '');
    },
    async channels() {
      return hub.channels();
    },
    async 'channel-save'(message) {
      const {
        name, endpoints, models, key, modelProvider,
        note, modelSlots, authHeader, headers, extraEnv, transport, fallbackIds, channelEfforts,
      } = message;
      return hub.saveChannel({
        channelId: channelIdOf(message, true),
        name, endpoints, models, key, modelProvider,
        note, modelSlots, authHeader, headers, extraEnv, transport, fallbackIds, channelEfforts,
      });
    },
    async 'channel-use'(message) {
      let channelId;
      let on;
      if (message.channelId === null) {
        if (message.on === true) throw bad('channelId is required when on is true');
        if (message.on !== undefined && message.on !== false) throw bad('on must be true or false');
        channelId = null;
        on = false;
      } else {
        channelId = channelIdOf(message);
        if (message.on !== undefined && typeof message.on !== 'boolean') throw bad('on must be true or false');
        on = message.on ?? true;
      }
      if (message.restartLive !== undefined && typeof message.restartLive !== 'boolean') {
        throw bad('restartLive must be a boolean');
      }
      return hub.useChannel(channelId, str(message.backend, 128) ?? '', on, { restartLive: message.restartLive === true });
    },
    async 'channel-remove'(message) {
      return hub.removeChannel(channelIdOf(message));
    },
    async 'channel-models'(message) {
      const { endpoints, key, authHeader, headers } = message;
      return hub.channelModels({ channelId: channelIdOf(message, true), endpoints, key, authHeader, headers });
    },
    async 'channel-test'(message) {
      const { protocol, baseUrl, key, model, authHeader, headers, probe } = message;
      return hub.testChannel({
        channelId: channelIdOf(message, true),
        protocol: protocol === undefined ? undefined : str(protocol, 64),
        baseUrl, key, model, authHeader, headers, probe,
      });
    },
    'gateway-status'() {
      return hub.gatewayStatus();
    },
    async 'channel-route'(message) {
      const route = message.route === null ? null : str(message.route, 256);
      if (!route && route !== null) throw bad('route must be a route id or null');
      return hub.channelRoute(channelIdOf(message), route);
    },
    async list(message) {
      const listOpts = {
        locale: message.lang,
        refresh: message.refresh === true,
        only: message.only,
        mode: message.mode,
      };
      const snapshot = typeof hub.listSnapshot === 'function'
        ? await hub.listSnapshot(listOpts)
        : { backends: await hub.list(listOpts) };
      return {
        backends: snapshot.backends,
        ...(hub.maintenanceRevision !== undefined && { maintenanceRevision: hub.maintenanceRevision }),
        live: hub.liveSessions(),
      };
    },
    'backend-plugin'(message) {
      const backend = str(message.backend, 128);
      if (!backend) throw bad('backend is required');
      return hub.nativePlugin(backend, message.action, message.target, message.catalog);
    },
    'backend-launch-args'(message) {
      const backend = str(message.backend, 128);
      if (!backend) throw bad('backend is required');
      return hub.launchArgs(backend, message.args);
    },
    async 'backend-path-set'(message) {
      const backend = str(message.backend, 128);
      if (!backend) throw bad('backend is required');
      if (message.path !== undefined && message.path !== null && typeof message.path !== 'string') {
        throw bad('path must be a string or null');
      }
      return hub.setBackendPath(backend, message.path ?? null, { locale: message.lang });
    },
    settings(message) {
      const { idleMinutes, maxLive } = message;
      if (idleMinutes !== undefined && ![0, 5, 10, 30, 60].includes(idleMinutes)) throw bad('idleMinutes must be 0, 5, 10, 30 or 60');
      if (maxLive !== undefined && (!Number.isSafeInteger(maxLive) || maxLive < 1)) throw bad('maxLive must be a positive integer');
      return hub.settings({ idleMinutes, maxLive });
    },
    async sessions(message) {
      return catalog(str(message.backend, 128) ?? '', { cwd: str(message.cwd), locale: message.lang, cached: message.cached === true });
    },
    async preview(message) {
      const sessionId = str(message.sessionId, 512);
      if (!sessionId) throw bad('sessionId is required');
      const { limit } = message;
      if (limit !== undefined && !(Number.isInteger(limit) && limit > 0)) throw bad('limit must be a positive integer');
      const { before } = message;
      if (before !== undefined && !(Number.isSafeInteger(before) && before > 0)) throw bad('invalid preview cursor');
      return hub.preview(str(message.backend, 128) ?? '', sessionId, { cwd: folderOf(str(message.cwd)), limit, before });
    },
    async 'backend-enabled'(message) {
      const backend = str(message.backend, 128);
      if (!backend || typeof message.enabled !== 'boolean') throw bad('backend and enabled are required');
      return hub.setBackendEnabled(backend, message.enabled);
    },
    async uninstall(message) {
      const backend = str(message.backend, 128), target = str(message.target, 256);
      if (!backend || !target) throw bad('backend and target are required');
      return hub.uninstall(backend, target, progress => push({ op: 'install-progress', backend, requestId: message.id, ...progress }));
    },
    'backend-updates'(message) {
      return hub.updates(str(message.backend, 128), message.refresh === true, message.ifRevision);
    },
    'backend-versions'(message) {
      const backend = str(message.backend, 128);
      if (!backend) throw bad('backend required');
      return hub.versions(backend);
    },
    'backend-update'(message) {
      const backend = str(message.backend, 128), version = str(message.version, 100);
      if (!backend || !version) throw bad('backend and version required');
      if (message.verified === true && message.exact === true) throw bad('Choose verified or exact');
      const kind = message.verified === true ? 'verified' : message.exact === true ? 'version' : 'update';
      return hub.install(backend, progress => push({ op: 'install-progress', backend, requestId: message.id, ...progress }), kind, version);
    },
    'backend-reload'(message) {
      const backend = str(message.backend, 128);
      if (!backend) throw bad('backend required');
      return hub.install(backend, progress => push({ op: 'install-progress', backend, requestId: message.id, ...progress }), 'reload');
    },
    async install(message) {
      const backend = str(message.backend, 128) ?? '';
      return hub.install(backend, progress => push({ op: 'install-progress', backend, requestId: message.id, ...progress }));
    },
    async auth(message) {
      if (message.backend !== undefined) {
        if (!['status', 'login', 'cancel', 'submit', 'logout'].includes(message.action)) throw bad('action must be status, login, cancel, submit or logout');
        if (message.type !== undefined && message.type !== 'oauth' && message.type !== 'api_key') throw bad('type must be oauth or api_key');
        return hub.authBackend(str(message.backend, 128) ?? '', message.action, str(message.loginId, 128), message.force === true, message.code,
          str(message.provider, 128), message.type);
      }
      if (message.action !== 'status' && message.action !== 'login') throw bad('action must be status or login');
      return hub.auth(str(message.key, 1024) ?? '', message.action);
    },
    async organize(message) {
      const backend = str(message.backend,128), id = str(message.sessionId,512);
      if (!backend || !id) throw bad('backend and sessionId are required');
      return hub.organize(backend, id, message);
    },
    async open(message) {
      const backendId = str(message.backend, 128);
      if (!backendId) throw bad('backend is required');
      const mode = str(message.mode, 128) || undefined;
      const key = await hub.start({ backendId, opening: true, target: targetOf(message.target), ...(mode ? { mode } : {}) });
      const defer = message.deferCatalog === true;
      return message.feed === true ? hub.view(key, defer) : attach(key, defer, message.thin === true);
    },
    async attach(message) {
      const key = str(message.key, 1024) ?? '';
      const defer = message.deferCatalog === true;
      return message.feed === true ? hub.view(key, defer) : attach(key, defer, message.thin === true);
    },
    async 'release-idle'(message) {
      const key = str(message.key, 1024), instanceId = str(message.instanceId, 128);
      if (!key || !instanceId) throw bad('key and instanceId are required');
      await hub.releaseIdle(key, instanceId, message.ifUnused === true);
      return {};
    },
    async close(message) {
      await hub.close(str(message.key, 1024) ?? '');
      return {};
    },
    async 'close-all'(message) {
      const backend = message.backend === undefined ? undefined : str(message.backend, 128);
      if (message.backend !== undefined && !backend) throw bad('backend must be a nonempty backend id');
      return hub.closeAll(backend);
    },
    'history-older'(message) {
      const key = str(message.key, 1024), instance = str(message.instanceId, 128);
      if (!key || !instance || !Number.isSafeInteger(message.cursor) || message.cursor < 0) throw bad('invalid history cursor');
      return hub.olderHistory(key, instance, message.cursor);
    },
    'tool-detail'(message) {
      const key = str(message.key, 1024), instance = str(message.instanceId, 128), call = str(message.callId);
      if (!key || !instance || !call) throw bad('key, instanceId and callId are required');
      return hub.toolDetail(key, instance, call);
    },
    async capabilities(message) {
      return hub.capabilities(str(message.key, 1024) ?? '');
    },
    async workspace(message) {
      const key = str(message.key, 1024);
      if (!key) throw bad('key is required');
      const cwd = await hub.workspaceRoot(key);
      const onSize = message.measure === true
        ? size => push({ op: 'media-size', requestId: message.id, ...size }) : undefined;
      return fitting(message, await workspaceFiles(cwd, message, hub.sandboxFiles(key), onSize), 'workspace-file/too-large', 'workspace');
    },
    handoff(message) {
      return fitting(message, hub.handoff(str(message.key, 1024) ?? ''), 'handoff-too-large', 'handoff');
    },
    async submit(message) {
      const text = str(message.input?.text, 1024 * 1024);
      const clientMessageId = str(message.input?.clientMessageId, 256);
      if (text === undefined || !clientMessageId) throw bad('input.text and input.clientMessageId are required');
      const placement = PLACEMENTS.has(message.placement) ? message.placement : 'turn';
      const images = message.input.images;
      return hub.submit(str(message.key, 1024) ?? '', { text, clientMessageId, ...(message.input.attachments !== undefined && { attachments: message.input.attachments }), ...(images === undefined ? {} : { images }) }, placement);
    },
    async cancel(message) {
      return hub.cancel(str(message.key, 1024) ?? '', message.cause === 'interrupt' ? 'interrupt' : 'user', cancelTargetOf(message.target));
    },
    submission(message) {
      const clientMessageId = str(message.clientMessageId, 256);
      if (!clientMessageId) throw bad('clientMessageId is required');
      return hub.submission(str(message.key, 1024) ?? '', clientMessageId);
    },
    permission(message) {
      return hub.respondPermission(str(message.key, 1024) ?? '', str(message.requestId, 512) ?? '', decisionOf(message.decision));
    },
    question(message) {
      const answers = message.answers === null ? null : Array.isArray(message.answers?.answers) ? message.answers : undefined;
      if (answers === undefined) throw bad('answers must be { answers: [...] } or null');
      hub.answerQuestion(str(message.key, 1024) ?? '', str(message.requestId, 512) ?? '', answers);
      return {};
    },
    async model(message) {
      const model = str(message.model, 256);
      if (!model) throw bad('model is required');
      return hub.setModel(str(message.key, 1024) ?? '', model);
    },
    async mode(message) {
      const mode = str(message.mode, 256);
      if (!mode) throw bad('mode is required');
      return hub.setMode(str(message.key, 1024) ?? '', mode);
    },
    'harness-usage'(message) {
      if (message.detail !== undefined && !CONTEXT_DETAILS.has(message.detail)) throw bad('Invalid context detail');
      if (!message.key && message.backend) return hub.backendUsage(str(message.backend, 128), message.detail);
      return hub.usage(str(message.key, 1024) ?? '', message.detail);
    },
    async effort(message) {
      const effort = message.effort === null ? null : str(message.effort, 256);
      if (effort === undefined) throw bad('effort must be a level id or null');
      return (await hub.setEffort(str(message.key, 1024) ?? '', effort)) ?? {};
    },
    async compact(message) {
      await hub.compact(str(message.key, 1024) ?? '');
      return {};
    },
    async init(message) {
      await hub.init(str(message.key, 1024) ?? '');
      return {};
    },
    async context(message) {
      if (message.detail !== undefined && !CONTEXT_DETAILS.has(message.detail)) throw bad('detail must be summary or full');
      return hub.contextUsage(str(message.key, 1024) ?? '', message.detail);
    },
    async configure(message) {
      const id = str(message.option, 512);
      if (!id || !['boolean', 'string'].includes(typeof message.value)) throw bad('Invalid session option');
      return hub.configure(str(message.key, 1024) ?? '', id, message.value);
    },
    async goal(message) {
      if (!GOAL_ACTIONS.has(message.action)) throw bad('Unknown goal action');
      if (!['set', 'replace', 'next'].includes(message.action)) {
        await hub.goal(str(message.key, 1024) ?? '', message.action);
        return {};
      }
      const objective = str(message.objective, 64 * 1024);
      if (!objective?.trim()) throw bad('objective is required');
      const { tokenBudget } = message;
      if (tokenBudget !== undefined && !(Number.isSafeInteger(tokenBudget) && tokenBudget > 0)) throw bad('tokenBudget must be a positive integer');
      await hub.goal(str(message.key, 1024) ?? '', message.action, objective, tokenBudget);
      return {};
    },
    async 'subagent-stop'(message) {
      return { stopped: await hub.stopSubagent(str(message.key, 1024) ?? '', agentIdOf(message)) };
    },
    async 'subagent-history'(message) {
      const page = await hub.subagentHistory(str(message.key, 1024) ?? '', agentIdOf(message), windowOf(message.window));
      return fitting(message, page, 'subagent-history-too-large', 'subagent history page');
    },
    async 'mcp-access'() {
      if (!hub.mcpAccess) throw new AgentError('unsupported', 'MCP sharing is unavailable');
      await hub.refreshMcpSources?.();
      const data = await hub.mcpAccess.list();
      if (hub.mcpAccess.manager) {
        data.agentPolicy = hub.mcpAccess.agentPolicy.mode;
        data.reloads = hub.mcpReloads(data.servers);
      }
      return data;
    },
    async 'mcp-policy-set'(message) {
      if (!hub.mcpAccess?.manager) throw new AgentError('unsupported', 'MCP management is unavailable');
      const result = await hub.mcpAccess.setAgentPolicy(message.mode);
      hub.state.changed(true);
      return result;
    },
    async 'mcp-reload'(message) {
      await hub.reloadMcp(str(message.key, 1024) ?? '', str(message.instanceId, 128));
      return {};
    },
    async 'mcp-access-set'(message) {
      if (!hub.mcpAccess) throw new AgentError('unsupported', 'MCP sharing is unavailable');
      const saved = await hub.mcpAccess.save(message);
      if (!hub.mcpAccess.changed) hub.state?.changed(true);
      return saved;
    },
    async 'mcp-reconnect'(message) {
      await hub.reconnectMcp(str(message.key, 1024) ?? '', serverOf(message));
      return {};
    },
    async 'mcp-toggle'(message) {
      if (typeof message.enabled !== 'boolean') throw bad('enabled must be true or false');
      await hub.toggleMcp(str(message.key, 1024) ?? '', serverOf(message), message.enabled);
      return {};
    },
    async rename(message) {
      const title = str(message.title, 1024);
      if (!title?.trim()) throw bad('title is required');
      await hub.rename(str(message.key, 1024) ?? '', title);
      return {};
    },
    async 'task-stop'(message) {
      return { stopped: await hub.stopTask(str(message.key, 1024) ?? '', taskIdOf(message)) };
    },
    async 'task-output'(message) {
      return { text: await hub.taskOutput(str(message.key, 1024) ?? '', taskIdOf(message)) };
    },
    async account(message) {
      return hub.account(str(message.key, 1024) ?? '');
    },
    async panel(message) {
      const result = await hub.panel(str(message.key, 1024) ?? '', message);
      return fitting(message, result, 'panel-too-large', 'panel');
    },
    async review(message) {
      if (message.comment !== undefined && str(message.comment, 100_000) === undefined) throw bad('Invalid review comment.');
      const result = await hub.review(str(message.key, 1024) ?? '', {
        command: str(message.command, 256), instanceId: str(message.instanceId, 128),
        artifact: str(message.artifact), revision: str(message.revision), action: str(message.action), comment: message.comment,
      });
      return fitting(message, result, 'review-too-large', 'artifact');
    },
    async commands(message) {
      return { commands: await hub.commands(str(message.key, 1024) ?? '') };
    },
    async inventory(message) {
      return hub.inventory(str(message.key, 1024) ?? '');
    },
    async 'instruction-file'(message) {
      const path = str(message.path);
      if (!path) throw bad('path is required');
      return hub.instructionFile(str(message.key, 1024) ?? '', path);
    },
    async 'instruction-file-save'(message) {
      const path = str(message.path), text = str(message.text, MAX_MESSAGE);
      if (!path || text === undefined) throw bad('path and text are required');
      return hub.saveInstructionFile(str(message.key, 1024) ?? '', path, text);
    },
    async 'put-file'(message) {
      const name = str(message.name, 1024), data = str(message.data, MAX_MESSAGE);
      if (!name || data === undefined) throw bad('name and data are required');
      return hub.putFile(str(message.key, 1024) ?? '', { name, data, upload: str(message.upload, 64), more: message.more === true });
    },
  };
}

export function agentFailure(error) {
  return { code: error instanceof AgentError ? error.code : 'failed', message: String(error?.message ?? error) };
}

export async function runAgentCommand(commands, message) {
  try {
    if (!Object.hasOwn(commands, message?.op)) throw new AgentError('unknown-op', `unknown op ${String(message?.op)}`);
    return { ok: true, result: await commands[message.op](message) };
  } catch (error) {
    return { ok: false, error: agentFailure(error) };
  }
}
