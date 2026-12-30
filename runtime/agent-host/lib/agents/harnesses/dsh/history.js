export async function replayDsh(events, id, native) {
  if (!native?.history || events.some(e => e.type === 'user.message' || e.type === 'assistant.message')) return { events };
  const history = await native.history();
  const seq = history.findLast(e => e.seq != null)?.seq ?? 0;
  const turn = history.reduce((n, e) => Math.max(n, e.turn ?? 0), 0);
  return { events: [...events, ...history], append: batch => batch.map(e => ({
    ...e, ...(e.seq != null && { seq: e.seq + seq }), ...(e.turn != null && { turn: e.turn + turn }),
  })) };
}
