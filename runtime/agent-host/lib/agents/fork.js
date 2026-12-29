import { AgentError } from './errors.js';

const textOf = e => e.text ?? e.blocks?.filter(b => b.type === 'text').map(b => b.text).join('') ?? '';

export function replyBoundary(events, through, matches) {
  let reply, user, selected;
  const discarded = new Set(events.filter(e => e.type === 'assistant.attempt.end' && e.outcome && e.outcome !== 'committed').map(e => e.attemptId));
  const finish = () => {
    if (reply && (through === undefined || reply.attemptId === through ||
        matches?.(through, reply))) selected = { reply, user };
    reply = user = undefined;
  };
  let running = false;
  for (const e of events) {
    if (e.parentCallId) continue;
    if (e.type === 'turn.start') {
      if (reply && !running) finish();
      if (running) user = undefined;
      reply = undefined;
      running = true;
    } else if (e.type === 'user.message' && (!e.source || e.source === 'user')) {
      if (!running) finish();
      user = e;
      reply = undefined;
    } else if (e.type === 'assistant.message' && textOf(e).trim() && !discarded.has(e.attemptId)) {
      reply = e.interrupted || e.phase === 'commentary' ? undefined : e;
    } else if (e.type === 'turn.end') {
      if (['completed', 'success', 'done'].includes(e.reason?.kind ?? e.outcome ?? 'completed')) finish();
      running = false;
      reply = user = undefined;
    }
  }
  if (!running) finish();
  if (!selected) throw new AgentError('reply-unavailable', 'No completed reply at this position');
  return { ...selected, events: events.slice(0, events.indexOf(selected.reply) + 1).filter(e =>
    !e.parentCallId && (e.type === 'user.message' && (!e.source || e.source === 'user') ||
    e.type === 'assistant.message' && !discarded.has(e.attemptId) && !e.interrupted && textOf(e).trim())) };
}
