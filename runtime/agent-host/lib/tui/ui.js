import { noticeText } from './labels.js';

export const cancel = Symbol('cancel');
export const option = (label, value, detail = '') => ({ label: String(label), value, detail: String(detail || '') });
export const items = (object) => Object.entries(object).map(([id, label]) => option(label, id));

// Keep the row identity local. Values may contain private Host data.
function identity({ value, label }) {
  if (value && typeof value === 'object') return value.key ?? value.id ?? value.path ?? label;
  return value;
}

export class UI {
  serial = 0;
  constructor(send) {
    this.send = send;
  }
  notice(text) {
    this.send({ notice: noticeText(String(text)) });
  }
  // Keep fast transitions silent and never spin while waiting for a choice.
  wait() {
    this.timer = setTimeout(() => {
      this.pending = true;
      this.send({ pending: true });
    }, 180);
    this.timer.unref();
  }
  ready() {
    clearTimeout(this.timer);
    if (this.pending) this.send({ pending: false });
    this.pending = false;
  }
  ask(spec) {
    this.ready();
    if (this.active) this.active.reject(cancel);
    return new Promise((resolve, reject) => {
      const id = ++this.serial;
      if (!spec.editor) this.visible = id;
      this.active = { id, resolve, reject };
      this.send({ menu: { id, ...spec } });
    });
  }
  // Keep the last page painted until its replacement is ready, even if
  // loading that page needs a round trip to another host.
  finish() {
    this.ready();
    if (this.visible !== undefined) this.send({ dismiss: this.visible });
    this.visible = undefined;
  }
  dismiss() {
    if (this.active) this.answer({ id: this.active.id, cancel: true });
    this.finish();
  }
  answer(result) {
    const pending = this.active;
    if (!pending || pending.id !== result.id) return;
    this.active = undefined;
    if (result.cancel) pending.reject(cancel);
    else pending.resolve(result);
  }
  async choose(title, rows, detail = '', { cursor, ...extras } = {}) {
    if (!rows.length) throw Error('No entries · ' + title);
    const { anchor, ...position } = cursor || {};
    if (anchor !== undefined && (!rows[position.selected] || identity(rows[position.selected]) !== anchor)) {
      const found = rows.findIndex((row) => identity(row) === anchor);
      position.selected = found < 0 ? Math.min(position.selected, rows.length - 1) : found;
    }
    const { index, open, filter, value } = await this.ask({
      title,
      detail,
      rows: extras.hive ? rows : rows.map(({ label, detail }) => ({ label, detail })),
      ...position,
      ...extras,
    });
    // Live rows may have changed between drawing a frame and receiving Enter.
    if (extras.hive && value !== undefined) {
      Object.assign(cursor, { anchor: value, value: filter });
      return value;
    }
    if (cursor) Object.assign(cursor, { selected: index, value: filter, anchor: identity(rows[index]) });
    return extras.allowOpen ? { value: rows[index].value, open } : rows[index].value;
  }
  async menu(title, rows, visit, detail = '', cursor = {}, settings = {}) {
    for (;;) {
      const choice = await this.choose(title, typeof rows === 'function' ? rows() : rows, detail, {
        ...settings,
        cursor,
      });
      try {
        return await visit(choice);
      } catch (e) {
        if (e !== cancel) throw e;
      }
    }
  }
  async prompt(title, value = '', settings = {}) {
    const { text } = await this.ask({ title, value, input: true, ...settings });
    return settings.secret ? text : text.trim();
  }
  async confirm(title, detail = '') {
    if (!(await this.choose(title, [option('Cancel', false), option('Confirm', true)], detail))) throw cancel;
  }
  async view(title, data, kind = 'assistant') {
    const text = typeof data === 'string' ? data : JSON.stringify(data, null, 2);
    await this.ask({ title, view: { kind, text: text || 'No content' } });
  }
  async edit(title, text) {
    return (await this.ask({ title, value: text, editor: true })).text;
  }
}
