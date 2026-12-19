// Only the bundled DSH process has this IPC channel. The parent owns session
// lifetimes and loans a fresh set of scoped MCP clients to each agent.
import { createSessionDeletion } from '../session-deletion.js';
import { createRequire } from 'node:module';
import { randomUUID } from 'node:crypto';
import { mcpEntries } from '../agents/mcp-access.js';
import { modelId, sessionEvent, streamEvent } from './dsh-events.js';

async function open(ctx, { sessionId, resume, cwd, servers }) {
  const require = createRequire(ctx.get('profileContext').installAnchor);
  const sdk = name => import(require.resolve('@deepseek-ai/dsh-' + name));
  const { installModelSelection } = await sdk('agent');
  const presets = ctx.get('agentPresets');
  const preset = !resume && presets ? (await presets.resolve()).id : undefined;
  const options = {
    agentOptions: ctx.get('agentDefaultModel').currentSelection(),
    async setup(scope, agent) {
      installModelSelection(scope);
      if (presets) await presets.mount(scope, preset ?? presets.presetForSession(agent.session) ?? (await presets.resolve()).id);
      if (!servers.length) return;
      const client = await sdk('mcp-client');
      await Promise.all(servers.map(({ name, command, args, env }) => scope.plugin(client, {
        transport: 'stdio', serverName: name, command, args, env, cwd: agent.session.header.cwd,
        ...(name === 'phone' && { dshGoPhoneCaller: true }), failOnStartupError: false,
      })));
    },
  };
  const agents = ctx.get('agents');
  if (resume) return agents.resume({ ...options, resumeSessionId: sessionId });
  return agents.create({ ...options, sessionId, meta: { cwd, agentPreset: preset } });
}

function parseModel(model) {
  const split = model.indexOf('/');
  if (split < 1) throw new Error('invalid-model');
  return { provider: model.slice(0, split), model: model.slice(split + 1) };
}

async function effortOptions(ctx, selection) {
  const current = selection?.reasoningEffort;
  if (!selection?.provider || !selection.model) return { current, levels: [] };
  const info = await ctx.get('llm').resolveModelInfo(selection.provider, selection.model, AbortSignal.timeout(5000))
    .catch(() => undefined);
  const levels = (info?.reasoning?.efforts ?? []).map(({ id, name, description }) => ({ id, label: name ?? id, description }));
  return { current, levels };
}

export function mountMobileChild(ctx, skips = () => false) {
  const live = new Map();
  const send = payload => { if (process.connected) process.send(payload); };
  const emit = (sessionId, ...events) => send({ op: 'events', sessionId, events });
  const status = status => ({ type: 'session.status', status });
  const controller = () => ctx.get('sessionController');

  ctx.on('session/event', (session, event) => {
    const item = live.get(session.id);
    if (!item) return;
    const converted = sessionEvent(event, item.attempt);
    if (event.type === 'assistant/message') item.attempt = undefined;
    if (converted) emit(session.id, converted);
  });
  ctx.on('agent/assistant-stream', ({ agent, frame }) => {
    const item = live.get(agent.session.id);
    if (!item) return;
    if (frame.type === 'start') item.attempt = frame.attemptId;
    const event = streamEvent(frame);
    if (event) emit(agent.session.id, event);
  });
  ctx.on('agent/status', ({ agent, status: value }) => {
    const id = agent.session.id;
    if (live.has(id)) emit(id, status(value === 'idle' ? 'idle' : 'running'));
  });
  ctx.on('agent/disposed', ({ agent }) => {
    const id = agent.session.id;
    if (live.delete(id)) emit(id, status('disposed'));
  });

  // The initiating Hub session is the only UI answering these requests.
  function hold(event, kind) {
    ctx.on(event, (request, next) => {
      const { agent, signal, toolName, callId, reason, questions } = request;
      const sessionId = agent?.session.id;
      const item = live.get(sessionId);
      if (!item || signal?.aborted) return next();
      const requestId = randomUUID();
      return new Promise(resolve => {
        const abort = () => settle(null);
        const settle = value => {
          signal?.removeEventListener('abort', abort);
          item.pending.delete(requestId);
          const allowed = value?.kind === 'allow-once' || value?.kind === 'allow-always';
          const result = kind === 'question' ? value ?? { answers: [] } : allowed ? 'allowed-once' : 'rejected';
          emit(sessionId, { type: kind + '.settled', requestId, outcome: kind === 'question' ? (value ? 'answered' : 'cancelled') : result }, status('running'));
          resolve(result);
        };
        item.pending.set(requestId, settle);
        signal?.addEventListener('abort', abort, { once: true });
        const detail = kind === 'question' ? { questions } : { callId, toolName, reason, options: [
          { id: 'allow', kind: 'allow-once', label: 'Allow' }, { id: 'deny', kind: 'reject', label: 'Reject' },
        ] };
        emit(sessionId, status('requires-action'), { type: kind + '.request', request: { requestId, ...detail } });
      });
    }, true);
  }
  hold('approval/request', 'permission');
  hold('user-questions/request', 'question');

  async function dispatch(msg) {
    const { sessionId, op } = msg;
    if (op === 'catalog') return [...mcpEntries(ctx).values()].map(row => row.available ? row : { ...row, settings: null });
    if (op === 'delete') return createSessionDeletion(ctx, {}).remove(sessionId);
    if (op === 'list') {
      const { items } = await controller().list({}, AbortSignal.timeout(14000));
      return items.filter(row => row.origin !== 'subagent' && (!msg.cwd || row.cwd === msg.cwd)).map(row => ({
        id: row.sessionId, cwd: row.cwd, updatedAt: row.updatedAt, createdAt: row.updatedAt,
        title: { text: row.projections?.values?.title ?? '' },
      }));
    }
    if (op === 'preview') {
      const address = { kind: 'session', sessionId };
      const page = await controller().events({ address, maxMessages: msg.limit }, AbortSignal.timeout(14000));
      const events = page.records.map(({ event }) => sessionEvent(event)).filter(Boolean);
      return { events, hasEarlier: page.hasMore };
    }
    if (op === 'open') {
      const handle = await open(ctx, msg);
      const { agent } = handle;
      try {
        if (skips(agent) || agent.session.header.origin === 'subagent') throw new Error('not a chat session');
        const selection = agent.model.current();
        const model = modelId(selection);
        const effort = await effortOptions(ctx, selection);
        const cwd = agent.session.header.cwd;
        const events = [{ type: 'session.ready', model, cwd, effort: effort.current }];
        for (const event of agent.session.snapshotEvents()) {
          const converted = sessionEvent(event);
          if (converted) events.push(converted);
        }
        live.set(sessionId, { handle, pending: new Map() });
        return { model, cwd, events, effort };
      } catch (error) { await handle.dispose(); throw error; }
    }
    const item = live.get(sessionId);
    if (!item) throw new Error('session-closed');
    switch (op) {
      case 'prompt': {
        const { content, requestId, mode } = msg;
        return controller().prompt({ sessionId, content, requestId, mode }, AbortSignal.timeout(60000));
      }
      case 'cancel':
        controller().cancel({ sessionId });
        return { outcome: 'confirmed' };
      case 'rename': return controller().rename({ sessionId, title: msg.title });
      case 'answer': return item.pending.get(msg.requestId)?.(msg.value);
      case 'models': {
        const llm = ctx.get('llm');
        const groups = await Promise.all(llm.listProviders().map(async provider =>
          (await llm.listModels(provider.id)).map(m => ({ id: provider.id + '/' + m.id, label: m.name ?? m.id }))));
        return groups.flat();
      }
      case 'effort':
      case 'model': {
        const next = op === 'effort' ? { ...item.handle.agent.model.current(), reasoningEffort: msg.effort } : parseModel(msg.model);
        const { selected } = await controller().selectModel({ sessionId, ...next });
        const effort = await effortOptions(ctx, selected);
        emit(sessionId, { type: 'model.changed', model: modelId(selected) },
          { type: 'effort.changed', effort: effort.current, levels: effort.levels });
        return;
      }
      case 'close':
        live.delete(sessionId);
        for (const settle of item.pending.values()) settle(null);
        return item.handle.dispose();
      default: throw new Error('unsupported');
    }
  }
  function receive(msg) {
    if (!msg?.id) return;
    dispatch(msg).then(result => send({ op: 'response', id: msg.id, result }),
      error => {
        send({ op: 'response', id: msg.id, error: 'dsh-' + msg.op });
      });
  }
  process.on('message', receive);
  ctx.effect(() => () => process.off('message', receive), 'mobile agent bridge');
}
