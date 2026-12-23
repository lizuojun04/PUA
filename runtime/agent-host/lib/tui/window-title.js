import { tmux } from './config.js';

export class WindowTitle {
  pending = Promise.resolve();
  constructor(pane) {
    this.pane = pane;
  }
  set(title) {
    const name = title?.replace(/[\p{Cc}#]/gu, '');
    if (name === this.name) return this.pending;
    const previous = this.name;
    this.name = name;
    this.pending = this.pending
      .then(() => (name ? this.rename(name, !previous) : this.restore(previous)))
      .catch(() => {});
    return this.pending;
  }
  async rename(name, first) {
    const target = ['-t', this.pane];
    const args = [];
    if (first) {
      const mode = await tmux('show-options', '-wqv', ...target, 'automatic-rename');
      args.push('set-option', '-woqF', ...target, '@pua-original', mode + ':#{window_name}', ';');
    }
    await tmux(
      ...args,
      'set-option', '-p', ...target, '@pua-title', name, ';',
      'rename-window', ...target, '--', name,
    );
  }
  async restore(previous) {
    const target = ['-t', this.pane];
    const state = await tmux(
      'set-option', '-pu', ...target, '@pua-title', ';',
      'display-message', '-p', ...target, '#{window_name}\n#{@pua-original}', ';',
      'list-panes', ...target, '-F', '#{@pua-title}',
    );
    const [current, saved, ...panes] = state.split('\n');
    const other = panes.find(Boolean);
    if (other) {
      if (current === previous) await tmux('rename-window', ...target, '--', other);
      return;
    }
    const args = ['set-option', '-wu', ...target, '@pua-original'];
    if (current === previous && saved) {
      const split = saved.indexOf(':');
      const mode = saved.slice(0, split);
      args.push(';', 'rename-window', ...target, '--', saved.slice(split + 1));
      args.push(';', 'set-option', mode ? '-w' : '-wu', ...target, 'automatic-rename');
      if (mode) args.push(mode);
    }
    await tmux(...args);
  }
}
