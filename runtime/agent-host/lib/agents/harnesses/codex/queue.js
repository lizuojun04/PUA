import { randomUUID } from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';
import { action, done, input, panel, select, text } from '../../session-panels.js';
import { promptText } from './messages.js';

const title = 'App Server queue';
const optional = (id, label, value) => ({ ...input(id, label, value), required: false });

// Codex records embedded placeholders in UTF-8 bytes, not JS string offsets.
function editText(part, prefix, components, values) {
  const source = Buffer.from(part.text);
  let previous = 0, body = '';
  const elements = [];
  const append = (end, index) => {
    const field = prefix + '_' + index;
    if (components) components.push(optional(field, 'Text', source.subarray(previous, end).toString()));
    else body += values[field];
  };
  for (const [i, element] of (part.text_elements ?? []).entries()) {
    const { start, end } = element.byteRange;
    if (start < previous || end < start || end > source.length) throw new Error('Invalid placeholder boundary');
    append(start, i);
    const fixed = source.subarray(start, end).toString();
    components?.push(text('Placeholder', fixed));
    const offset = Buffer.byteLength(body);
    body += fixed;
    elements.push({ ...element, byteRange: { start: offset, end: Buffer.byteLength(body) } });
    previous = end;
  }
  append(source.length, elements.length);
  return { ...part, text: body, text_elements: elements };
}

function edit(row, snapshot) {
  const simple = row.input.length === 1 && row.input[0].type === 'text' && !row.input[0].text_elements?.length;
  const components = [];
  if (simple) components.push(input('body', 'Message', row.input[0].text));
  else for (const [i, part] of row.input.entries()) {
    const key = 'part' + i;
    components.push({ type: 'toggle', id: key, label: 'Keep ' + (i + 1) + ' · ' + part.type, value: true });
    if (part.type === 'text') editText(part, key, components);
    else if ('path' in part) {
      if ('name' in part) components.push(optional(key + 'name', 'Name', part.name));
      components.push(optional(key + 'path', 'Path', part.path));
    } else components.push(text('Attachment', part.fileId || part.type));
  }
  return { title, state: { row, simple, snapshot }, components,
    actions: [row.id ? action('save', 'Save changes') : action('save', 'Submit to server queue', 'This may start a turn immediately. Submit?'),
      action('append', 'Add another part')] };
}

function edited({ row, simple }, values) {
  if (simple) return [{ ...row.input[0], text: values.body }];
  const parts = [];
  for (const [i, part] of row.input.entries()) {
    const key = 'part' + i;
    if (!values[key]) continue;
    if (part.type === 'text') parts.push(editText(part, key, null, values));
    else if ('path' in part) parts.push({ ...part, path: values[key + 'path'],
      ...('name' in part && { name: values[key + 'name'] }) });
    else parts.push(part);
  }
  return parts;
}

export function queue(api, idle) {
  const list = async () => {
    const entries = new Map();
    let cursor;
    do {
      const page = await api.call('thread/queue/list', { threadId: api.threadId, cursor });
      for (const row of page.data) {
        const preview = promptText(row.input).replace(/\s+/g, ' ').slice(0, 100) || row.input.map(p => p.type).join(', ');
        entries.set(entries.size + 1 + ' · ' + preview, row);
      }
      cursor = page.nextCursor;
    } while (cursor);
    return { title, state: entries, components: [text('Scope', 'The server can start a submission immediately when idle. Ctrl+S uses a separate queue.'),
      ...(entries.size ? [select('item', 'Message', [...entries.keys()])] : [])],
      actions: [action('new', 'New message'), action('refresh', 'Refresh'), ...(entries.size ? [
        action('edit', 'Edit message'), action('front', 'Move to front'), action('move', 'Move to position'),
        action('start', 'Start turn', 'Run this message?'), action('delete', 'Delete', 'Delete this queued message?'),
      ] : [])] };
  };
  const blank = { type: 'text', text: '', text_elements: [] };
  const modify = async ({ action: id, state, values }) => {
    if (id === 'refresh') return list();
    if (id === 'new') return edit({ input: [blank] });
    if (id === 'edit') return edit(state.get(values.item), state);
    if (id === 'append') return { title, state: { ...state, row: { ...state.row, input: edited(state, values) } },
      components: [select('type', 'Type', ['text','mention','skill','localImage','localAudio'])], actions: [action('insert','Add')] };
    if (id === 'insert') {
      const type = values.type;
      const part = type === 'text' ? blank : { type, path: '', ...(['mention','skill'].includes(type) && { name: '' }) };
      return edit({ ...state.row, input: [...state.row.input, part] }, state.snapshot);
    }
    if (id === 'move') return { title, state: { snapshot: state, row: state.get(values.item) },
      components: [select('position','Final position', [...state.keys()].map((_,i) => String(i + 1)))],
      actions: [action('reorder','Move')] };
    const threadId = api.threadId;
    const snapshot = state instanceof Map ? state : state.snapshot;
    const row = state instanceof Map ? state.get(values.item) : state.row;
    if (snapshot) {
      const current = await list();
      if (!isDeepStrictEqual([...snapshot.values()], [...current.state.values()])) {
        current.components.unshift(text('Conflict', 'The queue changed. Nothing was overwritten. Review the current messages.'));
        return current;
      }
    }
    const queuedSubmissionId = row.id;
    const expected = snapshot && [...snapshot.values()];
    const index = expected?.findIndex(item => item.id === queuedSubmissionId);
    if (id === 'save') {
      const input = edited(state, values);
      if (!input.length || input.some(p => ('path' in p && !p.path.trim()) || ('name' in p && !p.name.trim())) ||
          input.every(p => p.type === 'text' && !p.text.trim())) return done('Provide a message and complete each attachment.');
      if (row.id) {
        const { queuedSubmission } = await api.call('thread/queue/update', { threadId, queuedSubmissionId, input,
          responsesapiClientMetadata: row.responsesapiClientMetadata });
        expected[index] = queuedSubmission;
      } else {
        const { queuedSubmission } = await api.call('thread/queue/add', { threadId, clientUserMessageId: randomUUID(), input });
        const page = await list();
        if (![...page.state.values()].some(r => r.id === queuedSubmission.id))
          return done('Accepted by the server and no longer waiting in the queue.');
        return page;
      }
    } else if (id === 'start') {
      if (!idle()) return done('Wait for the current turn and local queue to finish.');
      await api.call('thread/queue/start', { threadId, queuedSubmissionId });
      return done('Started');
    } else if (id === 'front' || id === 'reorder') {
      expected.splice(index, 1);
      expected.splice(id === 'front' ? 0 : Number(values.position) - 1, 0, row);
      await api.call('thread/queue/reorder', { threadId, queuedSubmissionIds: expected.map(v => v.id) });
    } else if (id === 'delete') {
      const result = await api.call('thread/queue/delete', { threadId, queuedSubmissionId });
      if (!result.deleted) return done('Message is no longer queued.');
      expected.splice(index, 1);
    }
    const current = await list();
    if (!isDeepStrictEqual(expected, [...current.state.values()])) {
      current.components.unshift(text('Queue changed', 'The queue moved on during the update. Review the latest messages before editing again.'));
    }
    return current;
  };
  let writing = Promise.resolve();
  return panel('server-queue', title, list, ctx => {
    const result = writing.then(() => modify(ctx));
    writing = result.then(() => {}, () => {});
    return result;
  });
}
