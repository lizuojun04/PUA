export const MAX_LOG = 20_000;

export function compactHistory(events, instanceId) {
  const calls = new Map(), results = new Map(), folded = new Map();
  for (const event of events) {
    if (event.parentCallId || !event.callId) continue;
    const index = event.type === 'tool.call' ? calls : event.type === 'tool.result' ? results : null;
    if (index) index.set(event.callId, index.has(event.callId) ? null : event);
  }
  for (const event of results.values()) {
    if (!event || event.isError || event.images?.length) continue;
    const call = calls.get(event.callId);
    if (!call || !['read', 'terminal', 'diff', 'generic'].includes(call.presentation?.card) ||
        !['read', 'terminal', 'diff'].includes(event.presentation?.card)) continue;
    const { argsJson, presentation, ...head } = call;
    const { diffs, content, output, ...label } = presentation;
    const { structured, presentation: result, text, content: parts, ...tail } = event;
    if (JSON.stringify([argsJson, diffs, content, output, structured, result, text, parts]).length < 4096) continue;
    const files = diffs ?? result.diffs ?? structured?.diffs;
    const changes = files?.map(({ path, oldText, newText, oldStart }) => ({
      path, kind: oldText === null ? 'add' : newText === null || (oldStart && newText === '') ? 'delete' : 'edit',
    }));
    if (changes?.length) label.diffs = changes;
    folded.set(call, { ...head, argsJson: argsJson?.length > 4096 ? '{}' : argsJson,
      presentation: label, detailRef: instanceId });
    if (changes?.length) tail.presentation = { card: result.card, diffs: changes };
    folded.set(event, tail);
  }
  return events.map(event => folded.get(event) ?? event);
}

export const notesOf = event => {
  switch (event.type) {
    case 'assistant.delta': return { k: `a/${event.parentCallId ?? ''}/${event.attemptId}` };
    case 'assistant.attempt.end': return { x: `a/${event.parentCallId ?? ''}/${event.attemptId}` };
    case 'tool.progress': return { k: `p/${event.parentCallId ?? ''}/${event.callId}`, x: `p/${event.parentCallId ?? ''}/${event.callId}` };
    case 'tool.output': return { k: `o/${event.parentCallId ?? ''}/${event.callId}` };
    case 'tool.result': return { x: `o/${event.parentCallId ?? ''}/${event.callId}` };
    case 'context.usage': if (event.parentCallId) return;
    case 'host.state': return { k: event.type, x: event.type };
  }
  return undefined;
};

export const logOf = live => [...recovery(live), ...[...live.feed.entries.values()]
  .map(([, event]) => event).filter(event => !event.type.startsWith('host.'))];

export function recovery(live) {
  return [...live.retained.values()].filter(item => item.pos <= live.feed.floor)
    .sort((a, b) => a.pos - b.pos).map(item => item.event);
}

export function retain(live, pos, event) {
  const { type } = event;
  const key = event.request?.requestId ?? event.requestId ?? event.askId ?? event.id;
  switch (type) {
    case 'ask.request': case 'permission.request': case 'question.request':
      live.retained.set('request/' + key, { pos, event });
      break;
    case 'ask.settled': case 'permission.settled': case 'question.settled':
      live.retained.delete('request/' + key);
      break;
    case 'session.reset':
      if (!event.parentCallId) live.retained.clear();
      break;
    case 'turn.end':
      if (!event.parentCallId) {
        for (const name of live.retained.keys()) if (name.startsWith('request/') && !live.retained.get(name).event.parentCallId) live.retained.delete(name);
      }
      break;
    case 'pending.changed':
      if (event.items?.length) live.retained.set(type, { pos, event: { type, items: event.items } });
      else live.retained.delete(type);
      break;
    case 'command.started': live.retained.set('command/' + event.id, { pos, event }); break;
    case 'command.result': live.retained.delete('command/' + event.id); break;
    case 'rate-limit': case 'context.usage': case 'context.capacity':
    case 'goal.change': case 'effort.changed': case 'mode.changed': case 'commands.changed':
      if (!event.parentCallId) live.retained.set(type, { pos, event });
  }
}
