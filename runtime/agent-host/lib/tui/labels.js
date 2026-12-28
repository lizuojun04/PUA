export const availableAgent = agent => agent.installed && agent.enabled !== false;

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

export const english = text => /\p{Script=Han}/u.test(text) ? undefined : text;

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
  const name = english(label) || modes.get(id) || id;
  return [name, english(description) ?? (id === 'full-access' ? 'Disable sandbox and approvals' : '')];
}

const commandDescriptions = new Map([
  ['review', 'Review working changes, a branch, a commit, or custom instructions'],
  ['diff', 'Show the diff from the latest turn'],
  ['plan', 'Switch to Plan mode with an optional prompt'],
  ['usage', 'Show usage limits and reset times'],
]);

export function nativeCommandHint(command) {
  const description = english(command.description) || commandDescriptions.get(command.name.replace(/^\//, ''));
  return [english(command.argumentHint), description].filter(Boolean).join(' · ');
}
