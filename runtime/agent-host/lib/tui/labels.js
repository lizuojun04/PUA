// A shared session may have been opened by a client in another language.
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
  // Codex uses the same ID for two very different permission policies.
  if (id === 'auto' && label === '审批（无沙箱）') {
    return ['Approval (no sandbox)', 'Commands and edits require approval. No system sandbox.'];
  }
  const name = english(label) || modes.get(id) || id;
  return [name, english(description) ?? (id === 'full-access' ? 'Disable sandbox and approvals' : '')];
}
