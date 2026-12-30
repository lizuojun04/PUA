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

export function acpForms(emit, lane) {
  const pending = new Map();
  let seq = 0;
  const urls = new Set();
  function askUrl({ sessionId, url, message, elicitationId }, signal) {
    let target;
    try { target = new URL(url); } catch { return { action: 'decline' }; }
    if (!elicitationId || urls.has(elicitationId) || !['http:', 'https:'].includes(target.protocol) ||
        target.username || target.password || /[\s\x00-\x1f\x7f]/u.test(url)) return { action: 'decline' };
    const requestId = 'url:' + ++seq;
    const caution = target.protocol === 'http:' || target.hostname.includes('xn--') ? 'Check the address carefully. ' : '';
    const question = { id: requestId, header: 'Open in browser', hideCustomInput: true,
      question: [caution + 'Open this URL in your own browser only if you trust it.', '    ' + target.href,
        String(message ?? '').split(/\r?\n/).map(s => '    ' + s).join('\n')].join('\n\n'),
      options: [{ label: 'I opened the link' }, { label: 'Decline' }] };
    urls.add(elicitationId);
    return new Promise(resolve => {
      wait(requestId, { sessionId, elicitationId, resolve }, signal);
      emit([{ type: 'question.request', ...(lane?.(sessionId) && { parentCallId: lane(sessionId) }), request: { requestId, questions: [question] } }]);
    });
  }
  function wait(requestId, entry, signal) {
    pending.set(requestId, entry);
    if (!signal) return;
    const cancel = () => finish(requestId);
    signal.addEventListener('abort', cancel, { once: true });
    const resolve = entry.resolve;
    entry.resolve = result => { signal.removeEventListener('abort', cancel); resolve(result); };
  }
  function finish(requestId, answers) {
    const entry = pending.get(requestId);
    if (!entry) return false;
    if (entry.elicitationId) {
      const value = answers?.answers?.[0]?.selected?.[0];
      if (answers && !['I opened the link', 'Decline'].includes(value)) throw new AgentError('bad-request', 'Choose a URL action');
      const action = !answers ? 'cancel' : value === 'Decline' ? 'decline' : 'accept';
      if (action !== 'accept') urls.delete(entry.elicitationId);
      pending.delete(requestId);
      entry.resolve({ action });
      emit([{ type: 'question.settled', requestId }]);
      return true;
    }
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
    owns: id => urls.has(id),
    complete(id) {
      if (!urls.delete(id)) return;
      for (const [requestId, entry] of pending) if (entry.elicitationId === id) finish(requestId);
      emit([{ type: 'notice', level: 'info', text: 'Browser interaction completed' }]);
    },
    get size() { return pending.size; },
    cancelAll(sessionId) { for (const [id, item] of pending) if (!sessionId || item.sessionId === sessionId) finish(id); },
    finish,
    ask(params, signal) {
      const { sessionId, mode, message, requestedSchema, toolCallId } = params;
      if (mode === 'url') return askUrl(params, signal);
      if ((mode && mode !== 'form') || requestedSchema?.type !== 'object' || !requestedSchema.properties)
        throw new AgentError('unsupported', 'Only form questions are supported');
      const requestId = 'form:' + ++seq;
      const fields = Object.entries(requestedSchema.properties).map(([id, schema]) =>
        field(id, schema, requestedSchema.required?.includes(id) ?? false, message));
      if (!fields.length) throw new AgentError('unsupported', 'Empty form');
      return new Promise(resolve => {
        wait(requestId, { sessionId, fields, resolve }, signal);
        emit([{ type: 'question.request', ...(lane?.(sessionId) && { parentCallId: lane(sessionId) }), request: { requestId, toolCallId, questions: fields.map(f => f.question) } }]);
      });
    },
  };
}
