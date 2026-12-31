
export const cancel = Symbol('cancel');
export const option = (label, value, detail = '') => ({ label: String(label), value, detail: String(detail || '') });
export const items = (object) => Object.entries(object).map(([id, label]) => option(label, id));

export function grouped(...sections) {
  return sections.filter(rows => rows.length).flatMap((rows, group) =>
    group ? rows.map(row => ({ ...row, group })) : rows);
}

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
    this.send({ notice: String(text) });
  }
  wait() {
    this.timer = setTimeout(() => this.busy(), 180);
    this.timer.unref();
  }
  busy(label) {
    this.pending = true;
    this.send({ pending: true, label });
  }
  ready() {
    clearTimeout(this.timer);
    if (this.pending) this.send({ pending: false });
    this.pending = false;
  }
  ask({ onCancel, ...spec }) {
    this.ready();
    if (this.active) this.active.reject(cancel);
    return new Promise((resolve, reject) => {
      const id = ++this.serial;
      if (!spec.editor && !spec.clipboard) this.visible = id;
      this.active = { id, resolve, reject, review: spec.review, onCancel };
      this.send({ menu: { id, ...spec } });
    });
  }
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
    if (result.cancel) {
      pending.onCancel?.(result);
      pending.reject(cancel);
    } else pending.resolve(result);
  }
  async choose(title, rows, detail = '', { cursor, ...extras } = {}) {
    if (!rows.length) throw Error('No entries · ' + title);
    const { anchor, ...position } = cursor || {};
    if (anchor !== undefined && (!rows[position.selected] || identity(rows[position.selected]) !== anchor)) {
      const found = rows.findIndex((row) => identity(row) === anchor);
      position.selected = found < 0 ? Math.min(position.selected, rows.length - 1) : found;
    }
    const { index, open, filter, value, shortcut } = await this.ask({
      title,
      detail,
      rows: extras.hive ? rows : rows.map(({ label, detail, group, chatIcon }) => ({ label, detail, group, chatIcon })),
      ...position,
      ...extras,
    });
    if (extras.hive && value !== undefined) {
      Object.assign(cursor, { anchor: value, value: filter });
      return value;
    }
    if (cursor) Object.assign(cursor, { selected: index, value: filter, anchor: identity(rows[index]) });
    if (extras.folderShortcuts && shortcut) return { value: rows[index].value, shortcut };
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
  async confirm(title, detail = '', settings) {
    if (!(await this.choose(title, [option('Cancel', false), option('Confirm', true)], detail, settings))) throw cancel;
  }
  async view(title, data, kind = 'assistant', gallery = false, asset) {
    if (asset) {
      const show = text => this.ask({ title, view: { kind, asset, text }, gallery });
      const { step } = await show();
      return step === 'load' ? (await show(await data())).step : step;
    }
    const text = typeof data === 'string' ? data : JSON.stringify(data, null, 2);
    const result = await this.ask({ title, view: { kind, text: text || 'No content' }, gallery });
    return result.step;
  }
  async edit(title, text) {
    return (await this.ask({ title, value: text, editor: true })).text;
  }
}
