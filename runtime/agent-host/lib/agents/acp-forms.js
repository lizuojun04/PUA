import { AgentError } from './errors.js';

function field(id, schema, required, message) {
  const multi = schema.type === 'array', choices = multi ? schema.items : schema;
  if (!['array', 'string', 'boolean', 'integer', 'number'].includes(schema.type) || !choices)
    throw new AgentError('unsupported', 'Unsupported question field ' + id);
  const options = schema.type === 'boolean' ? [{ label: 'Yes', value: true }, { label: 'No', value: false }]
    : (choices.oneOf ?? choices.anyOf ?? choices.enum?.map((value, index) => ({
      const: value, title: choices.enumNames?.[index],
    })) ?? []).map(option => ({ label: option.title || String(option.const), value: option.const,
      description: option.description }));
  const titles = new Set(options.map(o => o.label));
  if (titles.size !== options.length) for (const option of options) option.label += ' (' + option.value + ')';
  if (multi && !options.length) throw new AgentError('unsupported', 'Unsupported list question ' + id);
  const question = { id, header: schema.title || id, question: message, detail: schema.description,
    options: options.map(({ label, description }) => ({ label, description })), multiSelect: multi,
    hideCustomInput: !!options.length, optional: !required };
  const invalid = () => { throw new AgentError('bad-request', 'Invalid answer for ' + question.header); };
  function read(answer) {
    const selected = answer?.selected ?? [];
    if (!Array.isArray(selected)) invalid();
    if (options.length) {
      const values = selected.map(label => options.find(o => o.label === label)?.value);
      if (values.includes(undefined) || (!multi && values.length > 1)) invalid();
      if (!values.length && !required) return;
      if (multi) {
        if (values.length < schema.minItems || values.length > schema.maxItems) invalid();
        return values;
      }
      if (!values.length) invalid();
      return values[0];
    }
    const text = answer?.custom;
    if (!required && !text) return;
    if (typeof text !== 'string') invalid();
    if (schema.type === 'string') {
      if (text.length < schema.minLength || text.length > schema.maxLength) invalid();
      return text;
    }
    const n = Number(text);
    if (!text.trim() || !Number.isFinite(n) || (schema.type === 'integer' && !Number.isInteger(n)) ||
        n < schema.minimum || n > schema.maximum) invalid();
    return n;
  }
  return { question, read };
}

export function acpForms(emit) {
  const pending = new Map();
  let seq = 0;
  function finish(requestId, answers) {
    const entry = pending.get(requestId);
    if (!entry) return false;
    const content = {};
    if (answers) {
      if (answers.answers.length !== entry.fields.length) throw new AgentError('bad-request', 'Incomplete form');
      for (const [index, item] of entry.fields.entries()) {
        const id = item.question.id, answer = answers.answers[index];
        if (answer?.id != null && answer.id !== id) throw new AgentError('bad-request', 'Unexpected question');
        const value = item.read(answer);
        if (value !== undefined) Object.defineProperty(content, id, { value, enumerable: true });
      }
    }
    pending.delete(requestId);
    entry.resolve(answers ? { action: 'accept', content } : { action: 'cancel' });
    emit([{ type: 'question.settled', requestId }]);
    return true;
  }
  return {
    get size() { return pending.size; },
    cancelAll() { for (const id of pending.keys()) finish(id); },
    finish,
    ask({ mode, message, requestedSchema, toolCallId }) {
      if ((mode && mode !== 'form') || requestedSchema?.type !== 'object' || !requestedSchema.properties)
        throw new AgentError('unsupported', 'Only form questions are supported');
      const requestId = 'form:' + ++seq;
      const fields = Object.entries(requestedSchema.properties).map(([id, schema]) =>
        field(id, schema, requestedSchema.required?.includes(id) ?? false, message));
      if (!fields.length) throw new AgentError('unsupported', 'Empty form');
      return new Promise(resolve => {
        pending.set(requestId, { fields, resolve });
        emit([{ type: 'question.request', request: { requestId, toolCallId, questions: fields.map(f => f.question) } }]);
      });
    },
  };
}
