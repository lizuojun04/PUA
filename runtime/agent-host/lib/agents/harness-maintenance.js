import { AgentError } from './errors.js';
import { cleanAgentDiagnostic } from './diagnostics.js';

export function resting(live, peers) {
  return live.session.status === 'idle' && !live.activeTurn && !live.cancellation && !live.claiming &&
    !live.queue.length && !live.nativePending && !live.pendingPermissions.size && !live.autoApprovedIds.size &&
    !peers?.expects(live.key) && ![...live.submissions.values()].some(s => s.receipt.state === 'received');
}

export function requireResting(lives, peers) {
  for (const live of lives) {
    if (!resting(live, peers))
      throw new AgentError('agent-busy', 'Finish working turns, pending approvals and queued messages first.');
  }
}

// Keep the host feed and every attachment alive across a process replacement.
// Replaying history into the feed would duplicate messages on every client.
async function resume(live, current, receive, restore) {
  const { sessionId } = live.session.ref;
  const cwd = live.session.cwd;
  // Codex creates its rollout only on the first turn. Never replace a saved
  // thread or a chat with any submitted input with a blank conversation.
  let next;
  try {
    next = await live.reopen({ kind: 'resume', sessionId, cwd });
  } catch (error) {
    if (live.backendId !== 'codex' || !live.created || live.firstInput || live.submissions.size ||
        !/no rollout found/i.test(error.message)) throw error;
    next = await live.reopen({ kind: 'create', cwd });
    live.branch.rebound = true;
  }
  try {
    if (!live.branch.rebound && next.ref.sessionId !== sessionId) throw new Error('The agent returned a different session');
    if (!current(live)) return await next.dispose();
    let buffered = [];
    const off = next.subscribe(batch => buffered ? buffered.push(batch) : receive(live, batch));
    const history = await next.history();
    if (!current(live)) { off(); return await next.dispose(); }
    const last = history.reduce((max, event) => Math.max(max, event.seq ?? -Infinity), -Infinity);
    live.session = next;
    live.unsubscribe = off;
    live.instructionFiles.clear();
    live.tellsContext = false;
    live.contextReads++;
    live.autoApprove = false;
    live.syntheticBypass = false;
    live.desiredMode = undefined;
    for (const batch of buffered) {
      const fresh = batch.filter(e => e.seq === undefined || e.seq > last);
      if (fresh.length) receive(live, fresh);
    }
    buffered = null;
    if (next.status === 'disposed') throw new Error('Agent exited during resume');
    if (current(live)) await restore(live);
  } catch (error) {
    if (live.session !== next) await next.dispose().catch(() => {});
    throw error;
  }
}

export async function replaceSessions({ lives, current, receive, restore, retire, stop, run, progress }) {
  const saved = new Map();
  const failed = [];
  try {
    for (const live of lives) {
      if (!current(live)) continue;
      const { effort, models } = live.session.capabilities;
      saved.set(live, { mode: live.desiredMode, model: models?.current().model, effort: effort?.current() });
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
        await resume(live, current, receive, () => restore(live, settings));
      } catch (error) {
        failed.push(cleanAgentDiagnostic(String(error.message)));
        await retire(live);
      }
    }
    if (failed.length) throw new AgentError('resume-failed', 'Could not restore ' + failed.length + ' session(s): ' + failed[0]);
  }
}
