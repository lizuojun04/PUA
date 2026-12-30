export function goalOperation(service, agent, { action, objective }) {
  const current = service.get(agent);
  if (action === 'get') return current ?? null;
  if (action === 'set' || (action === 'replace' && current?.phase === 'complete'))
    return service.create(agent, { objective });
  if (!current) throw new Error('No active goal');
  const { id, revision } = current;
  const ref = { id, revision };
  if (action === 'replace') return service.edit(agent, ref, { objective });
  if (action === 'pause') return service.pause(agent, ref);
  if (action === 'resume') return service.resume(agent, ref);
  if (action === 'clear') { service.clear(agent, ref); return null; }
  throw new Error('Unknown goal operation');
}

export function goalControls(request, emit) {
  return Object.fromEntries(['get', 'set', 'replace', 'pause', 'resume', 'clear'].map(action => [action,
    async objective => {
      const goal = await request({ op: 'goal', action, objective });
      if (action === 'get') emit([{ type: 'goal.change', operation: goal ? 'update' : 'clear', goal }]);
    },
  ]));
}
