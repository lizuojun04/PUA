import { createRequire } from 'node:module';
import { randomUUID } from 'node:crypto';
import { AgentError } from '../../errors.js';
import { deleteSession } from './deletion.js';
import { sessionEvent } from '../../dsh-events.js';
import { goalOperation } from './goals.js';
import { permissionSnapshot, setPermissionPreset, watchPermissions } from './permissions.js';

export const inject = ['agents'];

async function fork(ctx, agent, { anchor, title }) {
  const source = await ctx.get('sessionQuery').observeSession(agent.session.id);
  const sessionId = 'session-' + randomUUID();
  try {
    const events = source.events;
    const event = anchor.seq != null ? events[anchor.seq] :
      events.findLast(e => e.type === 'assistant/message' && e.data.turn === anchor.turn);
    if (event?.type !== 'assistant/message') throw new Error('Missing reply');
    const data = await source.data.fork(sessionId, { at: event.seq, meta: {} });
    const child = await ctx.get('agents').createFromData(data, {
      mode: 'create', agentOptions: agent.model.current(),
    });
    try { ctx.get('sessionTitle').rename(child.agent.session, title); }
    finally { await child.dispose(); }
    return { sessionId };
  } finally { source[Symbol.dispose](); }
}

export function apply(ctx) {
  const send = payload => { if (process.connected) process.send(payload); };
  const require = createRequire(ctx.get('profileContext').installAnchor);
  const fileTurns = new Map();
  async function run(message) {
    const { sessionId, op } = message;
    if (op === 'delete') return deleteSession(ctx, sessionId);
    const agent = ctx.get('agents').get(sessionId);
    if (!agent) throw new Error('Session closed');
    const title = ctx.get('sessionTitle');
    const goals = ctx.get('goals');
    switch (op) {
      case 'capabilities': return {
        presets: permissionSnapshot(ctx, agent.session),
        files: typeof ctx.get('attachments')?.admitEncodedFile === 'function',
        rename: !!title, fork: !!title && !!ctx.get('sessionQuery'),
        steer: typeof agent.steer === 'function', goals: !!goals,
        goal: goals?.get(agent),
      };
      case 'history': return agent.session.snapshotEvents().map(event => sessionEvent(event)).filter(Boolean);
      case 'rename': return title.rename(agent.session, message.title);
      case 'fork': return fork(ctx, agent, message);
      case 'goal': return goalOperation(goals, agent, message);
      case 'permission': return setPermissionPreset(ctx, agent.session, message.preset);
      case 'cancel': {
        const turn = fileTurns.get(sessionId);
        if (turn?.id === message.requestId) {
          turn.cancelled = true;
          if (turn.sent) agent.cancel({ kind: 'user' });
        }
        return;
      }
      case 'prompt':
      case 'steer': {
        const { createUserMessage } = await import(require.resolve('@deepseek-ai/dsh-llm'));
        const service = ctx.get('attachments');
        const parts = [];
        for (const part of message.content) {
          if (part.type === 'file') parts.push({ type: 'file', attachment: await service.admitEncodedFile(part) });
          else parts.push(part);
        }
        const content = await service.admitPromptContent(parts);
        const turn = fileTurns.get(sessionId);
        if (turn?.cancelled) return op === 'steer' ? { outcome:'busy' } : { stopReason:'cancelled' };
        const input = createUserMessage({ content, source: { kind: 'user', rpcId: message.requestId } });
        if (op === 'steer') {
          if (agent.status !== 'running') return { outcome: 'busy' };
          agent.steer(input);
          return { outcome: 'injected' };
        }
        if (agent.status !== 'idle') throw new Error('Agent busy');
        const start = agent.session.seq;
        turn.sent = true;
        agent.followup(input);
        do { await agent.whenIdle(); }
        while (await ctx.get('subagents')?.waitForTreeWork(agent) || agent.status !== 'idle');
        const reason = agent.session.snapshotEvents().findLast(e => e.seq >= start && e.type === 'turn/end')?.data.reason;
        if (!reason || ['error', 'blocked'].includes(reason.kind)) throw new Error('File turn failed');
        return { stopReason: reason.kind === 'max-tokens' ? 'max_tokens' :
          ['interrupted', 'aborted'].includes(reason.kind) ? 'cancelled' : 'end_turn' };
      }
      default: throw new Error('Unknown session operation');
    }
  }
  const receive = request => {
    if (request?.channel !== 'pua') return;
    const { id, op, sessionId } = request;
    if (op === 'prompt') fileTurns.set(sessionId, { id: request.requestId });
    run(request).finally(() => {
      if (op === 'prompt') fileTurns.delete(sessionId);
    }).then(result => send({ id, result }), error => send({
      id, error: error instanceof AgentError ? { code: error.code, message: error.message } : 'DSH rejected ' + op,
    }));
  };
  ctx.on('session/event', (session, event) => {
    if (event.type === 'goal/change') send({ sessionId: session.id, goal: event.data });
  });
  watchPermissions(ctx, (sessionId, presets) => send({ sessionId, presets }));
  process.on('message', receive);
  process.channel?.unref();
  ctx.effect(() => () => process.off('message', receive), 'PUA session controls');
}
