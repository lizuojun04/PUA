import { cancel } from './ui.js';
import { cleanAgentDiagnostic } from '../agents/diagnostics.js';

export const section = (label) => ({ kind: 'section', label });
export const field = (name, label, placeholder = '', options = {}) => ({ name, label, placeholder, ...options });
export const secret = (name, label, placeholder = '') => field(name, label, placeholder, { secret: true });
export const button = (name, label) => ({ name, label, kind: 'button' });
export const toggle = (name, label, refresh = false) => ({ name, label, kind: 'toggle', refresh });
export const check = (name, label, refresh = false) => ({ name, label, kind: 'check', refresh });
export const choice = (name, label, options, refresh = false) => ({
  name,
  label,
  kind: 'choice',
  refresh,
  choices: Object.entries(options).map(([value, label]) => ({ value, label })),
});
export function jsonField(text, label) {
  try {
    return JSON.parse(text);
  } catch {
    throw Error('Invalid JSON · ' + label);
  }
}
export const csv = (text) => [
  ...new Set(
    text
      .split(/[,\n]/)
      .map((s) => s.trim())
      .filter(Boolean),
  ),
];

// Drafts belong to this invocation. Only an explicit submit may commit them.
export async function form(ui, { title, values = {}, fields, submit, action, focus, save = 'Save' }) {
  let first, message, error;
  for (;;) {
    const rows = typeof fields === 'function' ? fields(values) : fields;
    const reply = await ui.ask({
      title,
      form: {
        fields: [...rows, button(':save', save), button(':cancel', 'Cancel')],
        values: { ...values },
        focus,
        first,
        message,
        error,
      },
    });
    if (reply.action === ':cancel') throw cancel;
    Object.assign(values, reply.values);
    focus = reply.focus;
    first = reply.first;
    message = error = undefined;
    try {
      if (reply.action === ':save') return await submit(values);
      const result = await action?.(reply.action, values);
      if (result?.focus) focus = result.focus;
      if (result?.revealSection) {
        const at = rows.findIndex((row) => row.name === reply.action);
        first = Math.max(0, rows.slice(0, at).findLastIndex((row) => row.kind === 'section'));
      }
      message = result?.message;
    } catch (e) {
      if (e === cancel) continue;
      error = cleanAgentDiagnostic(e.message);
      for (const row of rows)
        if (row.secret && values[row.name]) error = error.replaceAll(values[row.name], '[redacted]');
    }
  }
}
