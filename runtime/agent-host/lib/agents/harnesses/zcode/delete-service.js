import { pathToFileURL } from 'node:url';
import { existsSync } from 'node:fs';
import { join } from 'node:path';

const entry = pathToFileURL(process.argv[1]);
const { ZcodeAcpServer } = await import(new URL('./server.js', entry));

async function syncIndex(taskId, sessionId, workspacePath) {
  const { softDeleteTask } = await import(new URL('./tasks-index.js', entry));
  const { clearArchivedSessions } = await import(new URL('./archive-store.js', entry));
  const { zcodeHomeDir } = await import(new URL('./utils.js', entry));
  const indexed = !existsSync(join(zcodeHomeDir(), 'v2', 'tasks-index.sqlite')) ||
    await softDeleteTask({ taskId, workspacePath });
  const cleared = await clearArchivedSessions([taskId, sessionId]);
  return indexed && cleared;
}

// Only the running bridge knows the native ID behind a newly created ACP session.
const initialize = ZcodeAcpServer.prototype.initialize;
ZcodeAcpServer.prototype.initialize = async function (...args) {
  const result = await initialize.apply(this, args);
  ZcodeAcpServer.prototype.initialize = initialize;
  process.on('message', async ({ channel, id, sessionId, saved }) => {
    if (channel !== 'pua-delete') return;
    const reply = { channel, id };
    try {
      let taskId, workspacePath;
      if (saved) {
        const { listSessions } = await import(new URL('./handlers/session.js', entry));
        const { sessions } = await listSessions(this, {}, Number.MAX_SAFE_INTEGER);
        const row = sessions.find(item => item.sessionId === sessionId);
        taskId = row?.sessionId;
        workspacePath = row?.cwd;
      } else {
        taskId = this.resolveSid(sessionId);
        workspacePath = this.sessionCwds.get(sessionId) ?? this.projectCwd();
      }
      if (!taskId) throw new Error('ZCode has no saved session for this conversation.');
      const { sendV4Command } = await import(new URL('./v2/commands.js', entry));
      await sendV4Command(this, taskId, 'deleteSession');
      reply.deleted = sessionId;
      if (!await syncIndex(taskId, sessionId, workspacePath).catch(() => false)) {
        reply.warning = 'ZCode deleted the session but could not update its desktop index.';
      }
    } catch (error) {
      reply.error = error.message;
    }
    if (process.connected) process.send(reply);
  });
  process.channel.unref();
  return result;
};
