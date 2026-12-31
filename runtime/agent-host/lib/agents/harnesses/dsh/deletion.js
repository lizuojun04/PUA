import { AgentError } from '../../errors.js';

export function canDeleteSession(ctx) {
  return typeof ctx.get('workspaceRegistry')?.deleteSession === 'function' &&
    ctx.get('sessionPersistence')?.capabilities().delete === true;
}

const failures = new Map([
  ['WorkspaceUnknownSessionError', ['not-found', 'DSH session not found.']],
  ['WorkspaceSessionDeleteOriginError', ['session-related', 'Delete this subagent through its parent session.']],
  ['WorkspaceSessionDeleteUnsupportedError', ['unavailable', 'This DSH storage backend cannot delete sessions.']],
  ['WorkspaceSessionReleaseTimeoutError', ['session-active', 'DSH could not release this session.']],
  ['SessionAlreadyOwnedError', ['writer-held', 'Another process owns this DSH session. Close it before deleting.']],
]);

export async function deleteSession(ctx, id) {
  if (!canDeleteSession(ctx)) throw new AgentError('unavailable', 'Native DSH deletion is unavailable.');
  const activity = await ctx.waterfall('workspace/session-activity', { sessionId: id }, async () => []);
  if (activity.some(item => item.kind === 'turn')) {
    throw new AgentError('session-active', 'Finish or stop the current turn first.');
  }
  let removed;
  try {
    removed = await ctx.get('workspaceRegistry').deleteSession(id);
  } catch (error) {
    throw new AgentError(...(failures.get(error.name) ?? ['delete-failed', 'DSH could not delete the session. Refresh the session list.']));
  }
  if (removed?.[0] !== id) throw new AgentError('delete-unconfirmed', 'DSH did not confirm deletion.');
  return removed;
}
