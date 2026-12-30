import { randomUUID } from 'node:crypto';
import { action, done, input, panel, resourceContent, select, text } from '../../session-panels.js';

function browse({ history, older }, title, collect, extra, actions) {
  return async cursor => {
    const { events, next } = cursor == null ? { events: history(), next: older?.available() ? 0 : undefined }
      : await older.read(cursor);
    const items = new Map();
    for (const event of events.toReversed()) for (const [label, value] of collect(event))
      items.set((items.size + 1) + ' · ' + label, value);
    return { title, state: { items, next }, components: [
      ...(items.size ? [select('item', 'Reference', [...items.keys()])] : [text('History', 'No references on this page.')]),
      ...extra,
    ], actions: [...actions(!!items.size), ...(next != null ? [action('older', 'Earlier messages')] : [])] };
  };
}

export function references({ submit, ...context }) {
  const title = 'Mention';
  const list = browse(context, title, e => e.type === 'user.message' ?
    (e.blocks ?? []).filter(p => p.type === 'mention' && p.path).map(p => [p.name || p.path, p]) : [],
  [], any => [action('new', 'New mention'), ...(any ? [action('reuse', 'View or reuse')] : [])]);
  return panel('mention', title, () => list(), async ({ state, action: id, values }) => {
    if (id === 'older') return list(state.next);
    if (id !== 'send') {
      const ref = id === 'reuse' ? state.items.get(values.item) : {};
      return { title, components: [input('name','Name',ref.name), input('path','Native reference path',ref.path),
        input('message','Message')], actions: [action('send','Send with mention','Send this message with the selected reference?')] };
    }
    const { name, path, message } = values;
    const result = await submit({ text: '@' + path + ' ' + message, clientMessageId: randomUUID(),
      blocks: [{ type:'mention', name, path },{ type:'text', text:' ' + message }] });
    return done(result.accepted ? 'Sent' : result.reason || 'Message declined');
  });
}

export function outputs(context) {
  const title = 'Tool media';
  const list = browse(context, title, e =>
    (e.media ?? []).map(part => [e.label + ' · ' + part.type, part]), [],
  any => any ? [action('view', 'View resource')] : []);
  return panel('tool-media', title, () => list(), ({ state, values, action: id }) => {
    if (id === 'older') return list(state.next);
    const part = state.items.get(values.item);
    const data = /^data:([^,;]+);base64,(.+)$/.exec(part.url);
    const c = data ? resourceContent({ uri: part.type, mimeType: data[1], blob: data[2] })
      : text(part.url ? 'URL' : 'File ID', part.url ?? part.fileId);
    return { title, components: [c] };
  });
}
