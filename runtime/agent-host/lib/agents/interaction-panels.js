import { randomUUID } from 'node:crypto';
import { AgentError } from './errors.js';

const invalid = () => new AgentError('panel-invalid', 'Invalid panel or form values.');
const stale = () => new AgentError('panel-stale', 'Reopen the panel in this session.');
function string(value, required = false) {
  if (typeof value !== 'string' || (required && !value.trim())) throw invalid();
  return value;
}
function identifier(value, ids) {
  if (!/^[a-zA-Z][a-zA-Z0-9_-]*$/.test(string(value)) || ids.has(value)) throw invalid();
  ids.add(value);
  return value;
}

// Only the projected schema crosses the wire. State and callbacks stay on the Host.
function project(spec) {
  const fields = new Set(), actions = new Set();
  const components = spec.components.map(c => {
    const type = c.type;
    const label = string(c.label ?? '');
    if (['text','markdown','diff','image'].includes(type)) {
      if (type === 'image' && !/^[a-zA-Z0-9+/]+={0,2}$/.test(c.text)) throw invalid();
      return { type, label, text: string(c.text) };
    }
    if (type === 'table') {
      const columns = c.columns.map(v => string(v));
      if (!columns.length) throw invalid();
      const rows = c.rows.map(row => {
        if (row.length !== columns.length) throw invalid();
        return row.map(v => string(v));
      });
      return { type, label, columns, rows };
    }
    if (type === 'progress' && c.value >= 0 && c.value <= 1 && Number.isFinite(c.value))
      return { type, label, value: c.value };
    const id = identifier(c.id, fields);
    const field = { type, id, label: string(label, true) };
    if (type === 'input') return { ...field, value: string(c.value ?? ''), required: c.required === true };
    if (type === 'toggle') return { ...field, value: c.value === true };
    if (type === 'select') {
      const options = c.options.map(v => string(v, true));
      const value = c.value ?? options[0];
      if (!options.includes(value) || new Set(options).size !== options.length) throw invalid();
      return { ...field, value, options };
    }
    throw invalid();
  });
  return { title: string(spec.title, true), components,
    actions: (spec.actions ?? []).map(a => ({
      id: identifier(a.id, actions), label: string(a.label, true), disabled: a.disabled === true,
      ...(a.confirm && { confirm: string(a.confirm, true) }),
    })) };
}

function valuesOf(schema, values) {
  const result = {};
  for (const field of schema.components) {
    if (!field.id) continue;
    const value = values?.[field.id];
    if (field.type === 'toggle' ? typeof value !== 'boolean' :
        typeof value !== 'string' || (field.required && !value.trim()) ||
        (field.type === 'select' && !field.options.includes(value))) throw invalid();
    result[field.id] = value;
  }
  return result;
}

export class InteractionPanels {
  #live;
  #pending = new Map();
  #stop = new AbortController();
  #running = 0;
  constructor(live) { this.#live = live; }
  get busy() { return this.#running > 0; }
  close() { this.#stop.abort(); this.#pending.clear(); }

  open(command, plugin, args) {
    const ticket = randomUUID();
    this.#pending.set(command, { ticket, plugin, args });
    return { command, ticket, instanceId: this.#live.instanceId };
  }

  async request(message, plugin) {
    const { command, instanceId, ticket, action, values } = message;
    const task = this.#pending.get(command);
    if (!task || instanceId !== this.#live.instanceId || task.ticket !== ticket || task.plugin !== plugin) throw stale();
    if (message.close === true) {
      this.#pending.delete(command);
      return { closed: true };
    }
    if (task.running) throw stale();
    let fields;
    if (action !== undefined) {
      if (!task.schema?.actions.some(a => a.id === action && !a.disabled)) throw invalid();
      fields = valuesOf(task.schema, values);
    } else if (task.schema) return { schema: task.schema, ticket };
    task.running = true;
    this.#running++;
    try {
      const { session, backendId } = this.#live;
      const context = { args: task.args, backendId, sessionId: session.ref.sessionId, cwd: session.cwd, signal: this.#stop.signal };
      const result = action === undefined ? await plugin.open(context)
        : await plugin.action({ ...context, state: task.state, action, values: fields });
      if (this.#pending.get(command) !== task) throw stale();
      if (result?.closed === true) {
        this.#pending.delete(command);
        return { closed: true, notice: string(result.notice ?? '') };
      }
      task.schema = project(result);
      task.state = result.state;
      if (action !== undefined) task.ticket = randomUUID();
      return { schema: task.schema, ticket: task.ticket };
    } catch {
      if (this.#pending.get(command) !== task) throw stale();
      this.#pending.delete(command);
      throw new AgentError('panel-failed', 'The panel could not complete this operation.');
    } finally {
      task.running = false;
      this.#running--;
    }
  }
}
