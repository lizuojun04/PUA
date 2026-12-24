import { randomUUID } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { hostname } from 'node:os';
import { join } from 'node:path';
import { readFileSync, renameSync, writeFileSync } from 'node:fs';
import { desktop, formatNotification } from './delivery.js';
import { NotificationEvents } from './events.js';

export const defaults = {
  enabled: true, condition: 'Always', method: 'Auto',
  complete: true, failure: true, approval: true, question: true, tasks: true, maintenance: true,
  auth: true, usage: true, context: false, connection: true, stall: true, updates: false, transfers: false,
  workspace: true, title: true, duration: true, preview: false,
};
export const choices = { method: ['Auto', 'Desktop', 'Terminal'], condition: ['Always', 'Unfocused', 'Background sessions'] };

const send = (view, frame) => view.send(JSON.stringify(frame));
const native = () => process.platform === 'linux' && !!(process.env.DBUS_SESSION_BUS_ADDRESS || process.env.XDG_RUNTIME_DIR);

export class Notifications {
  clients = new Map();
  sinks = new Map();
  watches = new Set();
  active = new Map();
  lost = new Map();
  events = new NotificationEvents(item => this.publish(item));

  constructor(root, directory, deliver = desktop) {
    this.directory = directory;
    this.deliver = deliver;
    this.file = join(root, 'notifications.json');
    this.settings = { ...defaults };
    try { Object.assign(this.settings, JSON.parse(readFileSync(this.file, 'utf8'))); }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
  }

  configure(changes) {
    for (const [key, value] of Object.entries(changes)) {
      if (!Object.hasOwn(defaults, key) || !(Object.hasOwn(choices, key) ? choices[key].includes(value) : typeof value === 'boolean'))
        throw Error('Invalid notification setting');
    }
    const next = { ...this.settings, ...changes };
    writeFileSync(this.file + '.tmp', JSON.stringify(next), { mode: 0o600 });
    renameSync(this.file + '.tmp', this.file);
    const previewChanged = this.settings.preview !== next.preview || this.settings.enabled !== next.enabled || this.settings.question !== next.question;
    this.settings = next;
    if (previewChanged) for (const watch of this.watches) watch();
    if (!next.enabled) this.clear();
  }

  async command(view, m) {
    switch (m.action) {
      case 'watch':
        if (!this.sinks.has(view)) view.once('close', () => this.sinks.delete(view));
        this.sinks.set(view, m.preview === true);
        return {};
      case 'client':
        if (!this.clients.has(view)) view.once('close', () => this.clients.delete(view));
        this.clients.set(view, { alias: m.alias, key: m.key, focused: m.focused, terminal: m.terminal, ssh: m.ssh });
        return {};
      case 'test':
        return { via: await this.display({ group: 'test', agent: 'PUA', event: 'Notification test',
          title: 'Notifications are working' }, '', view) };
      case 'migration':
        this.publish({ group: 'maintenance', event: m.failed ? 'Handoff failed' : 'Handoff ready',
          error: !!m.failed, agent: typeof m.agent === 'string' ? m.agent : 'PUA' });
        return {};
      case 'settings':
        if (m.changes) this.configure(m.changes);
        return this.settings;
      default: throw Error('Unknown notification action');
    }
  }

  publish(item) {
    if (this.closed) return;
    for (const [sink, preview] of this.sinks)
      send(sink, { op: 'notification-event', item: preview ? item : { ...item, preview: undefined } });
    this.receive(item);
  }

  receive(item, alias = '') {
    this.display(item, alias).catch(() => {
      if (!this.clients.size) return;
      for (const view of this.clients.keys()) send(view, { op: 'notification-error' });
    });
  }

  async display(item, alias = '', test) {
    const { settings, clients } = this;
    if (this.closed) return;
    if (item.close) return this.withdraw(alias + '/' + item.close);
    const entries = [...clients];
    const match = c => c.alias === alias && c.key === item.key;
    if (!test) {
      if (!settings.enabled || !settings[item.group]) return;
      if (settings.condition === 'Unfocused' && entries.some(([, c]) => c.focused)) return;
      if (settings.condition === 'Background sessions' && item.key && entries.some(([, c]) => match(c))) return;
    }
    const id = 'pua-' + randomUUID();
    const key = item.token ? alias + '/' + item.token
      : item.key && entries.length ? JSON.stringify([alias, item.key, item.group]) : undefined;
    const entry = {};
    if (key) {
      this.withdraw(key);
      this.active.set(key, entry);
    }
    const current = () => !this.closed && (!key || this.active.get(key) === entry);
    const forget = () => { if (key && current()) this.active.delete(key); };
    const open = item.key && entries.length ? () => {
      const views = [...clients];
      const target = views.find(([, c]) => match(c)) ?? views.find(([, c]) => c.alias === alias) ?? views.at(-1);
      if (target && current()) send(target[0], { op: 'notification-open', host: alias, key: item.key });
    } : undefined;
    let name = alias || this.gateway?.name || hostname();
    if (alias.startsWith('@')) name = this.gateway?.state().devices.find(row => row.id === alias.slice(1))?.name || 'Paired computer';
    else if (alias) name = (await this.directory.read()).find(row => row.auth === 'openSsh' && row.host === alias)?.name || name;
    if (!current()) return;
    const notice = formatNotification(name, item, settings);
    const remoteTerminal = test ? clients.get(test)?.ssh && clients.get(test)?.terminal
      : entries.length && entries.every(([, c]) => c.ssh) && entries.some(([, c]) => c.terminal);
    if (settings.method === 'Desktop' || (settings.method === 'Auto' && !remoteTerminal && native())) {
      try {
        const close = await this.deliver(notice, open, forget);
        if (!current()) close();
        else if (key) entry.close = close;
        return 'Desktop';
      } catch (error) {
        if (settings.method === 'Desktop') { forget(); throw error; }
      }
    }
    if (!current()) return;
    const candidates = entries.filter(([view, c]) => c.terminal && clients.has(view));
    const target = test || (candidates.find(([, c]) => match(c)) || candidates.at(-1))?.[0];
    if (!clients.get(target)?.terminal) {
      forget();
      throw Error('No desktop or compatible Kitty terminal available');
    }
    send(target, { op: 'notification', token: id, notice });
    if (item.token) entry.close = () => { if (clients.has(target)) send(target, { op: 'notification', token: id }); };
    else forget();
    return 'Terminal';
  }

  withdraw(key) {
    this.active.get(key)?.close?.();
    this.active.delete(key);
  }

  connection(alias, online) {
    const lost = this.lost.get(alias);
    if (online) {
      clearTimeout(lost?.timer);
      this.lost.delete(alias);
      if (lost?.reported) this.receive({ group: 'connection', event: 'Connection restored', agent: 'PUA' }, alias);
    } else if (!lost && !this.closed) {
      const state = {};
      this.lost.set(alias, state);
      state.timer = setTimeout(async () => {
        state.reported = await this.display({ group: 'connection', event: 'Connection lost', agent: 'PUA', error: true }, alias).catch(() => false);
      }, 30000).unref();
    }
  }

  subscribe(channel, alias) {
    const view = new EventEmitter();
    view.close = () => view.emit('close');
    view.send = text => {
      const frame = JSON.parse(text);
      if (frame.op === 'notification-event') this.receive(frame.item, alias);
    };
    channel.attach(view);
    const watch = () => {
      const { enabled, question, preview } = this.settings;
      view.emit('message', JSON.stringify({ id: 1, op: 'notifications', action: 'watch', preview: enabled && question && preview }));
    };
    this.watches.add(watch);
    view.once('close', () => this.watches.delete(watch));
    watch();
  }

  clear() {
    for (const key of this.active.keys()) this.withdraw(key);
  }
  dispose() {
    this.clear();
    this.closed = true;
    for (const entry of this.lost.values()) clearTimeout(entry.timer);
    this.lost.clear();
    this.sinks.clear();
    this.watches.clear();
    this.clients.clear();
  }
}
