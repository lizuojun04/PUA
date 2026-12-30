const textOf = content => (content ?? []).filter(part => part.type === 'text').map(part => part.text).join('');
export const modelId = selection => selection?.model && selection.provider
  ? selection.provider + '/' + selection.model : selection?.model;

export function sessionEvent({ type, time, seq, data: d }, attempt) {
  const at = { time, seq, turn: d?.turn, step: d?.step };
  switch (type) {
    case 'turn/start': return { ...at, type: 'turn.start' };
    case 'turn/end': return { ...at, type: 'turn.end',
      reason: { kind: d.reason.kind, message: d.reason.error?.message ?? d.reason.message } };
    case 'goal/change': return { ...at, type: 'goal.change', operation: d.operation, goal: d.goal };
    case 'session/title': return { ...at, type: 'session.title', title: d.title };
    case 'user/message': {
      if (d.source?.kind !== 'user') return;
      const id = d.source?.rpcId ?? String(seq);
      return { ...at, type: 'user.message', source: 'user',
        id, anchor: id, text: textOf(d.content), blocks: [] };
    }
    case 'assistant/message': {
      const blocks = d.message.content.filter(p => ['text', 'reasoning'].includes(p.type))
        .map(({ type, text }) => ({ type, text }));
      const u = d.usage;
      const usage = u && { input: u.inputTokens, output: u.outputTokens, cacheRead: u.cacheReadTokens, cacheWrite: u.cacheWriteTokens };
      return { ...at, type: 'assistant.message', anchor: String(seq), canonical: true, attemptId: attempt ?? String(seq),
        usage, blocks };
    }
    case 'tool/call': return { ...at, type: 'tool.call', callId: d.callId, name: d.name, argsJson: d.arguments };
    case 'tool/result': return { ...at, type: 'tool.result', callId: d.message.toolCallId,
      isError: !!d.message.isError, text: textOf(d.message.content) };
    case 'request/context': return { ...at, type: 'context.capacity', contextWindow: d.contextWindow };
    case 'todo/write': return { ...at, type: 'todo.write', items: d.todos };
    case 'compaction/start': return { ...at, type: 'compaction.start', trigger: d?.trigger, preTokens: d?.preTokens };
    case 'compaction/end': return { ...at, type: 'compaction.end', ok: d?.ok ?? !d?.error,
      error: d?.error?.message ?? d?.error, postTokens: d?.postTokens, summary: d?.summary };
  }
}

export function streamEvent(frame) {
  const { attemptId, turn, step, time, chunk, index } = frame;
  switch (frame.type) {
    case 'start': return { type: 'assistant.attempt.start', attemptId, turn, step, time };
    case 'chunk':
      if (chunk.type === 'text-delta' || chunk.type === 'reasoning-delta') {
        return { type: 'assistant.delta', attemptId, index, time,
          delta: { kind: chunk.type === 'text-delta' ? 'text' : 'reasoning', text: chunk.text } };
      }
      break;
    case 'end': return { type: 'assistant.attempt.end', attemptId, outcome: frame.outcome.kind, time };
  }
}
