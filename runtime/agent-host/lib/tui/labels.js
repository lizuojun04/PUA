const effortLabels = new Map([
  ['', 'Provider default'],
  ['default', 'Default'],
  ['none', 'None'],
  ['minimal', 'Minimal'],
  ['low', 'Low'],
  ['medium', 'Medium'],
  ['high', 'High'],
  ['xhigh', 'Extra high'],
  ['max', 'Max'],
  ['ultra', 'Ultra'],
  ['persistent', 'Persistent'],
]);

export const effortLabel = (id, fallback) => effortLabels.get(id) ?? english(fallback) ?? id;

const english = text => /\p{Script=Han}/u.test(text) ? undefined : text;

const modes = new Map([
  ['custom', 'Custom'],
  ['default', 'Default'],
  ['plan', 'Plan'],
  ['read-only', 'Read only'],
  ['workspace-write', 'Workspace write'],
  ['danger-full-access', 'Full access'],
  ['full-access', 'Full access'],
  ['bypassPermissions', 'Bypass permissions'],
  ['acceptEdits', 'Accept edits'],
  ['dontAsk', 'Never ask'],
  ['auto', 'Default'],
]);

export function permissionOption(id, label, description) {
  if (id === 'auto' && label === '审批（无沙箱）') {
    return ['Approval (no sandbox)', 'Commands and edits require approval. No system sandbox.'];
  }
  const name = english(label) || modes.get(id) || id;
  return [name, english(description) ?? (id === 'full-access' ? 'Disable sandbox and approvals' : '')];
}

const noticeLabels = new Map([
  ['codex-model-stalled', 'The model is taking a long time to respond. Press Esc to interrupt.'],
  ['codex-hint:auth', 'Codex credentials are invalid or expired. Run `codex login` to sign in again.'],
  ['codex-hint:context', 'The context is full. Run /compact to continue.'],
  ['codex-hint:limit', 'Usage limit reached. Try again later.'],
  ['codex-hint:sandbox', 'Sandbox error. On Linux, install bubblewrap.'],
  ['codex-bwrap', 'bubblewrap was not found. Sandboxed commands may fail.'],
  ['codex-system-error', 'Codex reported a system error in this session.'],
  ['codex-settings-deferred', 'Codex will apply the new settings on the next turn.'],
  ['codex-plan-unavailable', 'Plan mode is unavailable.'],
  ['codex-goals-unsupported', 'This version of Codex does not support goals.'],
  ['codex-tasks-unsupported', 'This version of Codex does not support background task monitoring.'],
  ['codex-older-history', 'Could not load earlier messages. Reopen the session to retry.'],
]);

export function noticeText(text, key) {
  if (english(text) !== undefined) return text;
  if (text === '模型长时间无响应，可按 Esc 中断') return noticeLabels.get('codex-model-stalled');
  if (noticeLabels.has(key)) return noticeLabels.get(key);
  return text
    .replace(/^MCP 服务器 (.+?) 启动失败：/, 'MCP server $1 failed to start: ')
    .replace(/^Codex 会话 (.+?) 正被另一个 Codex 进程使用，先关闭那边再打开$/, 'Session $1 is open in another Codex process. Close it there first.')
    .replace(/^Codex 进程无法启动：/, 'Could not start Codex: ')
    .replace(/^Codex 进程退出，正在重连…$/, 'Codex exited. Reconnecting…')
    .replace(/^Codex 恢复缺口超过读取预算或游标失效，请重新打开会话$/, 'Codex could not recover this session. Reopen it to continue.')
    .replace(/^该会话已在别处关闭，仍可继续对话$/, 'Session closed elsewhere. You can still continue here.')
    .replace(/^该会话已在别处归档，仍可继续对话$/, 'Session archived elsewhere. You can still continue here.')
    .replace(/^该会话已在别处删除$/, 'Session deleted elsewhere.')
    .replace(/^无法开始实施计划：/, 'Could not start the plan: ')
    .replace(/^中断 15 秒未得到确认，已在本地结束本回合$/, 'No acknowledgement after 15 seconds. Turn stopped locally.')
    .replace(/^(.+?) 未经本版 PUA 验证（已验证：(.+)），继续运行$/, '$1 is not validated with PUA (tested versions: $2). Continuing.');
}

const commandDescriptions = new Map([
  ['review', 'Review working changes, a branch, a commit, or custom instructions'],
  ['diff', 'Show the diff from the latest turn'],
  ['plan', 'Switch to Plan mode with an optional prompt'],
  ['usage', 'Show usage limits and reset times'],
]);

export function nativeCommandHint(command) {
  const english = text => text && !/\p{Script=Han}/u.test(text) ? text : '';
  const description = english(command.description) || commandDescriptions.get(command.name.replace(/^\//, ''));
  return [english(command.argumentHint), description].filter(Boolean).join(' · ');
}
