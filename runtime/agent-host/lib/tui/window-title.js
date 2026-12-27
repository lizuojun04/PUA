import { basename } from 'node:path';
import { TmuxTitle } from './tmux-title.js';

const clean = text => text?.replace(/[\s\p{Cc}]+/gu, ' ').trim();
const join = (...parts) => parts.filter(Boolean).join(' · ');

function titles(app, head, completed, ssh) {
  const { log, link, settings } = app;
  const remote = clean(link.alias || (ssh ? settings.sshHostLabel || head.host : ''));
  const folder = head.cwd && basename(head.cwd);
  const offline = link.closed || ['Disconnected', 'Reconnecting'].includes(head.status);
  const compact = head.status !== 'Resuming' && (log.hostActivity?.kind === 'compaction' || log.compaction !== undefined);
  const waiting = head.status === 'Waiting';
  const spin = !offline && !waiting && (compact || ['Working', 'Sending', 'Resuming'].includes(head.status));
  const home = head.status === 'Home';
  let mark = '';
  if (offline) mark = '󰖪';
  else if (waiting) mark = [...log.pending.values()].some(e => e.type === 'permission.request') ? '' : '?';
  else if (spin) mark = '⠹';
  else if (home) mark = '';
  else if (log.failed) mark = '×';
  else if (completed) mark = '✓';

  const agent = clean(head.agent);
  // The sidebar may fall back to the first prompt. Never copy that fallback to the OS title.
  const title = !log.title && head.title === log.firstPrompt ? undefined : head.title;
  const name = compact ? 'Compacting' : clean(title) || folder;
  const tab = home ? join(remote, 'PUA') : join(remote, agent, name);
  const window = join(agent, compact ? name : folder || name);
  return {
    text: (spin ? '' : mark + ' ') + clean(tab),
    spin,
    // Window names are also interpreted by tmux as formats and command arguments.
    inner: mark + ' ' + Array.from(clean(window).replace(/[#;]/g, '')).slice(0, 26).join(''),
  };
}

export class WindowTitle {
  pending = Promise.resolve();
  constructor(pane, send, ssh = !!(process.env.SSH_CONNECTION || process.env.SSH_TTY)) {
    this.mux = pane && new TmuxTitle(pane);
    this.send = send;
    this.ssh = ssh;
  }

  update(app, head, edits) {
    if (app.settings.titles === false) return this.clear();
    if (this.id !== head.id || !app.log.finished) {
      this.id = head.id;
      this.done = false;
      clearTimeout(this.timeout);
    }
    // Only a live edit can signal completion. Replayed history is already read.
    if (app.log.finished && edits?.some(([, row]) => row.kind === 'completion')) {
      this.done = true;
      clearTimeout(this.timeout);
      if (app.notificationView?.focused !== false) {
        this.timeout = setTimeout(() => {
          this.done = false;
          app.header();
        }, 3000).unref();
      }
    }
    const next = titles(app, head, this.done, this.ssh);
    const prev = this.current;
    this.current = next;
    if (this.mux && (prev?.inner !== next.inner || this.refocus)) {
      this.refocus = false;
      this.pending = this.pending.then(() => this.mux.rename(next.inner, !prev))
        .catch(() => this.send({ notice: 'Could not update the tmux title' }));
    }
    if (prev?.text !== next.text || prev.spin !== next.spin) {
      this.pending = this.pending.then(() => {
        if (this.current?.text === next.text && this.current.spin === next.spin)
          this.send({ terminalTitle: { text: next.text, spin: next.spin } });
      });
    }
    return this.pending;
  }

  focus(app) {
    if (!this.current) return;
    this.done = false;
    clearTimeout(this.timeout);
    this.refocus = true;
    app.header();
  }

  clear() {
    if (!this.current) return this.pending;
    clearTimeout(this.timeout);
    this.current = undefined;
    this.done = false;
    this.send({ terminalTitle: null });
    if (this.mux) this.pending = this.pending.then(() => this.mux.restore())
      .catch(() => this.send({ notice: 'Could not restore the tmux title' }));
    return this.pending;
  }
}
