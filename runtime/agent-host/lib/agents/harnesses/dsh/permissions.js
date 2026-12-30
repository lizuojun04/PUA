import { AgentError } from '../../errors.js';

const labels = new Map([
  ['read-only', 'Read Only'],
  ['workspace-write', 'Workspace Write'],
  ['danger-full-access', 'Full Access'],
  ['auto', 'Auto'],
]);

export function permissionSnapshot(ctx, session) {
  const service = ctx.get('permissionPresets');
  if (!service) return;
  const options = service.catalog().options.map(({ value, name, description }) => ({
    id: value, label: name === value ? labels.get(value) ?? value : name, description,
  }));
  return { current: service.current(session), options };
}

export function setPermissionPreset(ctx, session, preset) {
  return ctx.get('permissionPresets').setPreset({ sessionId: session.id, preset });
}

export function watchPermissions(ctx, notify) {
  const pending = new Set();
  function schedule(session) {
    if (pending.has(session)) return;
    pending.add(session);
    queueMicrotask(() => {
      pending.delete(session);
      if (ctx.get('agents').get(session.id)?.session !== session) return;
      const snapshot = permissionSnapshot(ctx, session);
      if (snapshot) notify(session.id, snapshot);
    });
  }
  ctx.on('session/event', (session, event) => {
    if (['permission/preset', 'sandbox/mode', 'approval/policy'].includes(event.type)) schedule(session);
  });
  ctx.on('permission-presets/catalog-changed', () => {
    for (const agent of ctx.get('agents').list()) schedule(agent.session);
  });
}

export function permissionModes(snapshot, request, emit) {
  let { current, options } = snapshot;
  function update(next) {
    if (next.options) {
      const changed = JSON.stringify(options) !== JSON.stringify(next.options);
      options = next.options;
      if (changed) emit([{ type: 'configuration.changed' }]);
    }
    if (current === next.current) return;
    current = next.current;
    emit([{ type: 'mode.changed', modeId: current }]);
  }
  return {
    current: () => current,
    list: () => options,
    update,
    async set(preset) {
      let result;
      try { result = await request({ op: 'permission', preset }); }
      catch (cause) {
        throw new AgentError('permission-mode-failed', 'DSH could not switch permissions. ' + cause.message);
      }
      if (result?.currentValue !== preset)
        throw new AgentError('permission-mode-failed', 'DSH did not confirm the selected permissions.');
      update({ current: result.currentValue });
    },
  };
}
