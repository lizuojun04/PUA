import { copyReply, copyText, writeFormats } from './clipboard.js';
import { dimensions } from '../agents/image-input.js';
import { previewImage } from './images.js';
import { changeSession } from './session-options.js';
import { option } from './ui.js';

export const promptMime = 'application/x-pua-prompt+json';
const missing = '[Image not found]';
const escape = text => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

export async function promptFormats(app, row) {
  const bytes = Buffer.from(row.text);
  const parts = [], images = [];
  let start = 0, text = '', html = '';
  const append = s => {
    parts.push(s);
    text += s;
    html += escape(s);
  };
  for (const [i, [offset, n]] of row.imageMarks.entries()) {
    append(bytes.toString('utf8', start, offset));
    start = offset;
    const imageId = row.imageRefs?.[i];
    const base64 = imageId && await app.call('result-image', { imageId }).catch(error => {
      if (!['not-found', 'ENOENT', 'session-deleted'].includes(error.code)) throw error;
    });
    if (!base64) {
      parts.push(missing);
      text += missing;
      html += '<span style="color:red">' + missing + '</span>';
      continue;
    }
    const { mediaType } = dimensions(Buffer.from(base64, 'base64'));
    images.push({ mediaType, base64 });
    parts.push({ base64 });
    text += '[Image #' + n + ']';
    html += '<img src="data:' + mediaType + ';base64,' + base64 + '">';
  }
  append(bytes.toString('utf8', start));
  const data = JSON.stringify(parts);
  if (Buffer.byteLength(data) > 8 * 1024 * 1024) throw Error('Prompt exceeds the 8 MiB clipboard limit. Copy images individually.');
  const formats = { [promptMime]: data, 'text/plain': text, 'text/html': '<pre>' + html + '</pre>' };
  if (images.length === 1) formats[images[0].mediaType] = Buffer.from(images[0].base64, 'base64');
  return formats;
}

export function pastePrompt(app, data) {
  const parts = JSON.parse(data);
  if (!Array.isArray(parts) || !parts.length) throw Error('Invalid clipboard prompt');
  const decoded = parts.map(part => {
    if (typeof part === 'string') return part;
    if (typeof part?.base64 !== 'string') throw Error('Invalid clipboard image');
    const bytes = Buffer.from(part.base64, 'base64');
    const { mediaType } = dimensions(bytes);
    return { bytes, name: 'Clipboard.' + mediaType.slice(6) };
  });
  for (const part of decoded) {
    if (typeof part === 'string') {
      if (part) app.ui.send({ insert: part });
    } else app.addImage(part.name, part.bytes);
  }
}

export async function promptAction(app, { draft, prompt, choice }) {
  const { log, ui } = app;
  const row = log.rows[prompt];
  if (draft !== app.id || !['user', 'goal'].includes(row?.kind)) throw Error('Prompt no longer available');
  const count = row.imageMarks?.length || 0;
  const reply = log.replyRow(prompt);
  choice ??= await ui.choose('Prompt actions', [
    option(row.kind === 'goal' ? '󰆏  Copy goal' : '󰆏  Copy prompt', 'prompt', count ? count + (count === 1 ? ' image' : ' images') : ''),
    ...(reply ? [option('󰆏  Copy reply', 'reply')] : []),
    ...(app.caps?.fork && reply?.attemptId ? [option('  Fork after reply', 'fork')] : []),
    ...(count ? [option('󰋩  View images', 'images', count)] : []),
  ]);
  ui.finish();
  if (app.log !== log || row !== log.rows[prompt]) throw Error('Prompt no longer available');
  if (choice === 'reply') return copyReply(app, prompt);
  if (choice === 'fork') {
    if (!reply?.attemptId) throw Error('No completed reply at this position');
    return changeSession(app, { ...app.target, title: log.title }, 'fork', undefined, reply.attemptId);
  }
  if (choice === 'images') {
    if (!count) throw Error('No images in this prompt');
    const gallery = row.imageRefs?.map(id => log.pictures.get(id)).filter(Boolean);
    if (!gallery?.length) throw Error(missing);
    return previewImage(app, gallery, gallery[0]);
  }
  if (!count) return ui.notice(await copyText(ui, row.text, 'prompt'));
  await writeFormats(app, await promptFormats(app, row), 'prompt');
}
