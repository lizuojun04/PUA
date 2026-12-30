import { cleanAgentDiagnostic } from './diagnostics.js';
import { AgentError } from './errors.js';

export const full = 'full-access';

export function modeId(access, id) {
  return access?.id && id === access.id ? full : id;
}

export function modeDefaults(policy) {
  const { fullAccess: access, defaultModes } = policy;
  if (!access) return { defaultModes };
  return {
    defaultMode: full,
    defaultModes: [...(defaultModes ?? []).filter(id => modeId(access, id) !== full), full],
  };
}

export function currentMode(live) {
  const { access, processFull } = live;
  if (processFull || access?.fixed) return full;
  if (access?.process && !live.session.capabilities?.modes) return 'default';
  return modeId(access, live.session.capabilities?.modes?.current());
}

export function modeEvent(live, event) {
  if (!live.access || event.parentCallId) return event;
  const field = event.type === 'session.ready' ? 'permissionMode' : event.type === 'mode.changed' ? 'modeId' : null;
  if (!field) return event;
  const id = live.processFull || live.access.fixed ? full : modeId(live.access, event[field]);
  return id === event[field] ? event : { ...event, [field]: id };
}

export function sessionModes(live) {
  const { access, processFull } = live;
  const modes = live.session.capabilities?.modes;
  const current = currentMode(live);
  const native = modes?.list() ?? [];
  const target = access && native.find(o => o.id === access.id);
  if (!access || !(target || access.fixed || access.process || (access.launch && modes)))
    return modes ? { current, options: native } : null;

  const options = native.filter(o => o.id !== access.id && o.id !== full);
  if (access.process && !options.length) options.push({ id: 'default', label: 'Default' });
  const reload = access.process ? !processFull : !target && !!access.launch;
  return { current, options: [
    ...options.map(row => processFull ? { ...row, reload: true } : row),
    { id: full, label: 'Full Access', description: access.description ?? target?.description, ...(reload && { reload }) },
  ] };
}

export async function applyMode(live, id) {
  const { access, session } = live;
  if (access && currentMode(live) === id) return;
  const modes = session.capabilities?.modes;
  const native = id === full && access ? access.id : id;
  if (!modes?.list().some(o => o.id === native))
    throw new AgentError('unsupported', 'Mode not offered by this agent');
  try { await modes.set(native); }
  catch (error) {
    if (!access || error instanceof AgentError) throw error;
    throw new AgentError('permission-mode-failed', cleanAgentDiagnostic(error.message));
  }
  if (access && currentMode(live) !== id) throw new AgentError('permission-mode-failed', 'The agent did not apply the requested mode');
}
