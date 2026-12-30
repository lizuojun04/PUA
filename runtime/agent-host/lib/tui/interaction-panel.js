import { writeFile } from 'node:fs/promises';
import { panelVoice } from './panel-voice.js';
import { cancel, option } from './ui.js';

function table({ columns, rows }) {
  const line = cells => '| ' + cells.map(v => v.replaceAll('|', '\\|').replaceAll('\n', '<br>')).join(' | ') + ' |';
  return [line(columns), line(columns.map(() => '---')), ...rows.map(line)].join('\n');
}

export async function interactionPanel({ ui, link, key }, target) {
  let ticket = target.ticket;
  const call = fields => link.call({ op: 'panel', key, ...target, ticket, ...fields });
  let result = await call({});
  try {
    while (!result.closed) {
      ticket = result.ticket;
      const { title, components, actions } = result.schema;
      if (result.schema.voice) return await panelVoice(ui, call);
      const values = Object.fromEntries(components.filter(c => c.id).map(c => [c.id, c.value]));
      const cursor = {};
      for (;;) {
        const rows = components.map(c => option(c.label || c.type, c, c.id ? c.secret ? '•••' : String(values[c.id]) :
          c.type === 'progress' ? Math.round(c.value * 100) + '%' : ['image','file'].includes(c.type) ? c.mime : (c.text ?? c.columns.join(' · '))));
        for (const a of actions) rows.push(option(a.label, a, a.disabled ? 'Disabled' : '→'));
        rows.push(option('Close', null));
        const item = await ui.choose(title, rows, '', { fullscreen: true, cursor });
        if (!item) return;
        const { label, type, id, text } = item;
        try {
          if (type === 'input') values[id] = (await ui.ask({ title: label, value: values[id], input: true, secret: item.secret })).text;
          else if (type === 'file') {
            const path = await ui.prompt('Save on this device · ' + item.mime);
            if (path) {
              await writeFile(path, Buffer.from(text, 'base64'), { mode: 0o600, flag: 'wx' });
              ui.notice('Saved · ' + path);
            }
          }
          else if (type === 'select') values[id] = await ui.choose(label, item.options.map(v => option(v, v)), '',
            { selected: item.options.indexOf(values[id]) });
          else if (type === 'toggle') values[id] = !values[id];
          else if (type === 'table') await ui.view(label || title, table(item), 'markdown');
          else if (type === 'progress') continue;
          else if (type) await ui.view(label || title, text, { diff: 'code:diff', text: 'code:txt' }[type] ?? type);
          else if (!item.disabled) {
            const missing = components.find(c => c.required && !values[c.id].trim());
            if (missing) { ui.notice('Required · ' + missing.label); continue; }
            if (item.confirm) await ui.confirm(label, item.confirm);
            result = await call({ action: id, values });
            break;
          }
        } catch (error) { if (error !== cancel) throw error; }
      }
    }
    if (result.notice) ui.notice(result.notice);
  } finally {
    if (!result.closed) await call({ close: true }).catch(() => {});
  }
}
