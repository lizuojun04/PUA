export const cancel = Symbol('cancel');
export const option = (label, value, detail = '') => ({ label: String(label), value, detail: String(detail || '') });
export const items = (object) => Object.entries(object).map(([id, label]) => option(label, id));

export class UI {
  serial = 0;
  constructor(send) {
    this.send = send;
  }
  notice(text) {
    this.send({ notice: String(text) });
  }
  ask(spec) {
    this.dismiss();
    return new Promise((resolve, reject) => {
      const id = ++this.serial;
      this.active = { id, resolve, reject };
      this.send({ menu: { id, ...spec } });
    });
  }
  dismiss() {
    if (this.active) this.answer({ id: this.active.id, cancel: true });
  }
  answer(result) {
    const pending = this.active;
    if (!pending || pending.id !== result.id) return;
    this.active = undefined;
    this.send({ dismiss: result.id });
    if (result.cancel) pending.reject(cancel);
    else pending.resolve(result);
  }
  async choose(title, rows, detail = '', extras = {}) {
    if (!rows.length) throw Error('No entries · ' + title);
    const { index, open } = await this.ask({
      title,
      detail,
      rows: rows.map(({ label, detail }) => ({ label, detail })),
      ...extras,
    });
    return extras.allowOpen ? { value: rows[index].value, open } : rows[index].value;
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
