import { applyMode, currentMode } from './session-modes.js';
import { bundledPlugins } from './harness-plugins.js';
import { AgentError } from './errors.js';
import { cleanAgentDiagnostic } from './diagnostics.js';

export function trackMaintenance(backend, job, events) {
  const start = performance.now();
  const finish = (ok, detail) => {
    const outcome = {
      stage: 'finished', ok: ok && !job.failed,
      durationMs: Math.floor(performance.now() - start),
      ...(!ok && detail && { text: cleanAgentDiagnostic(detail) }),
    };
    for (const listener of job.listeners) listener(outcome);
    events?.maintenance(backend, job, outcome);
  };
  job.promise.then(result => finish(result?.ok !== false, result?.tail?.join('\n')),
    error => finish(false, error.message));
}

export function resting(live) {
  return !live.sessionReload && !live.refreshingMcp && live.session.status === 'idle' && !live.activity.background && !live.commands.busy && !live.activeTurn && !live.cancellation &&
    !live.queue.length && !live.nativePending && !live.asks.list().length && !live.pendingPermissions.size &&
    ![...live.submissions.values()].some(s => s.receipt.state === 'received');
}

export function requireResting(lives) {
  for (const live of lives) {
    if (!resting(live))
      throw new AgentError('agent-busy', 'Finish working turns, pending approvals and queued messages first.');
  }
}

async function resume(live, current, receive, restore, mode) {
  const { sessionId } = live.session.ref;
  const cwd = live.session.cwd;
  let opened, recreated = false;
  try {
    opened = await live.reopen({ kind: 'resume', sessionId, cwd }, mode);
  } catch (error) {
    if (!live.created || live.firstInput || live.submissions.size ||
        !bundledPlugins.get(live.backendId)?.services.canRecreate?.(error)) throw error;
    opened = await live.reopen({ kind: 'create', cwd }, mode);
    recreated = true;
  }
  const { session: next, processFull } = opened;
  try {
    if (!recreated && next.ref.sessionId !== sessionId) throw new Error('The agent returned a different session');
    if (!current(live)) return await next.dispose();
    let buffered = [];
    const off = next.subscribe(batch => buffered ? buffered.push(batch) : receive(live, batch));
    const history = await next.history();
    if (mode && (live.access || (live.sessionReload && next.capabilities.modes?.current() !== mode)))
      await applyMode({ access: live.access, session: next, processFull }, mode);
    if (!current(live)) { off(); return await next.dispose(); }
    const last = history.reduce((max, event) => Math.max(max, event.seq ?? -Infinity), -Infinity);
    if (next.status === 'disposed') throw new Error('Agent exited during resume');
    if (recreated) live.rebound = true;
    live.commands.close();
    live.session = next;
    live.processFull = processFull;
    live.unsubscribe = off;
    live.instructionFiles.clear();
    live.tellsContext = false;
    live.contextReads++;
    for (const batch of buffered) {
      const fresh = batch.filter(e => e.seq === undefined || e.seq > last);
      if (fresh.length) receive(live, fresh);
    }
    buffered = null;
    if (current(live)) await restore(live);
  } catch (error) {
    if (live.session !== next) await next.dispose().catch(() => {});
    throw error;
  }
}

export async function reloadSession(live, { current, receive, restore, retire }, mode) {
  requireResting([live]);
  const { models, effort } = live.session.capabilities;
  const settings = { model: live.route?.current ?? models?.current().model, effort: effort?.current() };
  const previous = currentMode(live);
  const open = next => resume(live, current, receive, () => restore(live, settings), next);
  live.sessionReload = true;
  try {
    live.unsubscribe();
    live.unsubscribe = undefined;
    await live.session.dispose();
    try {
      await open(mode ?? previous);
    } catch (error) {
      if (!current(live)) throw error;
      if (mode === undefined) {
        await retire(live);
        throw new AgentError('resume-failed', 'MCP reload failed: ' + cleanAgentDiagnostic(error.message));
      }
      try { await open(previous); }
      catch (rollback) {
        await retire(live);
        throw new AgentError('resume-failed', 'Could not restore the previous session: ' + cleanAgentDiagnostic(rollback.message));
      }
      throw new AgentError('permission-mode-failed', 'Could not switch permissions: ' + cleanAgentDiagnostic(error.message));
    }
  } finally {
    live.sessionReload = false;
  }
}

export async function replaceSessions({ lives, current, receive, restore, retire, stop, run, progress }) {
  const saved = new Map();
  const failed = [];
  try {
    for (const live of lives) {
      if (!current(live)) continue;
      const { effort, models } = live.session.capabilities;
      saved.set(live, { mode: currentMode(live), model: models?.current().model, effort: effort?.current() });
      live.unsubscribe();
      live.unsubscribe = undefined;
      await live.session.dispose();
    }
    await stop?.();
    return await run();
  } finally {
    if (saved.size) progress?.({ stage: 'restoring', text: 'Restoring idle sessions' });
    for (const [live, settings] of saved) {
      if (!current(live)) continue;
      try {
        const { mode, ...others } = settings;
        await resume(live, current, receive, () => restore(live, live.access ? others : settings), mode);
      } catch (error) {
        failed.push(cleanAgentDiagnostic(String(error.message)));
        await retire(live);
      }
    }
    if (failed.length) throw new AgentError('resume-failed', 'Could not restore ' + failed.length + ' session(s): ' + failed[0]);
  }
}
