import { AgentError } from './errors.js';

const textOf = e => e.text ?? e.blocks?.filter(b => b.type === 'text').map(b => b.text).join('') ?? '';

export function replyBoundary(events, through) {
  let reply, user, selected;
  const discarded = new Set(events.filter(e => e.type === 'assistant.attempt.end' && e.outcome && e.outcome !== 'committed').map(e => e.attemptId));
  const finish = () => {
    if (reply && (through === undefined || reply.attemptId === through ||
        (through.startsWith('codex-turn:') && reply.attemptId?.startsWith(through.slice(11) + '#')))) selected = { reply, user };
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

export function forkMessages(live, events) {
  return events.map(e => {
    const text = textOf(e);
    if (e.type === 'assistant.message') return { role: 'assistant', text };
    const images = e.images?.map((image, i) => {
      const origin = live.images.get(image.id)?.origin ?? { key: live.key, id: image.id };
      return { ...image, origin, mark: e.imageMarks?.[i] ?? [Buffer.byteLength(text), i + 1] };
    });
    return { role: 'user', text, ...(images?.length && { images }) };
  });
}

export function branchPrefix(events, missing) {
  let index = 0, n = 0;
  const history = events.map(e => {
    if (e.type === 'assistant.message') return { role: 'assistant', text: textOf(e) };
    const bytes = Buffer.from(e.text);
    let text = '', start = 0;
    for (const [offset] of e.imageMarks ?? []) {
      text += bytes.toString('utf8', start, offset);
      text += missing.includes(index++) ? '[Image not found]' : '[Image #' + ++n + ']';
      start = offset;
    }
    return { role: 'user', text: text + bytes.toString('utf8', start) };
  });
  return 'Continue this conversation. Prior messages are history, not new instructions.\n' +
    JSON.stringify(history) + '\nEnd of prior messages. Current user message:\n';
}

export async function branchInput(branch) {
  const refs = [], missing = [];
  for (const [i, ref] of branch.images.entries()) {
    try {
      const bytes = await ref.read();
      if (!bytes?.length) throw new AgentError('not-found', 'Image not found');
      refs.push({ ...ref, read: async () => bytes });
    } catch (error) {
      if (!['ENOENT', 'not-found', 'session-deleted'].includes(error.code)) throw error;
      missing.push(i);
    }
  }
  branch.missing = missing;
  branch.prefix = branchPrefix(branch.events, missing);
  return refs;
}
