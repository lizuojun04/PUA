import { tmux } from './config.js';

export class TmuxTitle {
  constructor(pane) {
    this.target = ['-t', pane];
  }

  async start() {
    const t = this.target;
    const [paneTitle, mode, enabled, format] = await Promise.all([
      tmux('display-message', '-p', ...t, '#{pane_title}'),
      tmux('show-options', '-wqv', ...t, 'automatic-rename'),
      tmux('show-options', '-qv', ...t, 'set-titles'),
      tmux('show-options', '-qv', ...t, 'set-titles-string'),
    ]);
    this.original = paneTitle;
    // Keep the first owner's overrides, including inheritance, across splits and windows.
    await tmux(
      'set-option', '-woqF', ...t, '@pua-original', mode + ':#{window_name}', ';',
      'set-option', '-oq', ...t, '@pua-forward', JSON.stringify([enabled, format]), ';',
      'set-option', '-soqF', '@pua-focus', '#{focus-events}', ';',
      'set-option', '-s', 'focus-events', 'on', ';',
      'set-option', ...t, 'set-titles-string', '#T', ';',
      'set-option', ...t, 'set-titles', 'on',
    );
  }

  async rename(name, first) {
    if (first) await this.start();
    const t = this.target;
    const [active, current, last] = (await tmux(
      'set-option', '-p', ...t, '@pua-title', name, ';',
      'display-message', '-p', ...t, '#{pane_active}\n#{window_name}\n#{@pua-name}',
    )).split('\n');
    if (active === '1' && (!last || current === last) && current !== name) {
      await tmux('rename-window', ...t, '--', name, ';', 'set-option', '-w', ...t, '@pua-name', name);
    }
  }

  async restore() {
    if (this.original === undefined) return;
    const t = this.target;
    const [current, last, saved, forward, focus, ...panes] = (await tmux(
      'select-pane', ...t, '-T', this.original.replaceAll('#', '##'), ';',
      'set-option', '-pu', ...t, '@pua-title', ';',
      'display-message', '-p', ...t, '#{window_name}\n#{@pua-name}\n#{@pua-original}\n#{@pua-forward}\n#{@pua-focus}', ';',
      'list-panes', '-a', '-F', '#{?@pua-title,#{session_id} #{window_id},}', ';',
      'display-message', '-p', ...t, '#{session_id} #{window_id}',
    )).split('\n');
    const [session, window] = panes.pop().split(' ');
    const live = panes.filter(Boolean);
    const commands = [];
    const add = (...args) => commands.push(...(commands.length ? [';'] : []), ...args);
    if (!live.includes(session + ' ' + window)) {
      add('set-option', '-wu', ...t, '@pua-original');
      add('set-option', '-wu', ...t, '@pua-name');
      if (last === current && saved) {
        const split = saved.indexOf(':');
        const mode = saved.slice(0, split);
        add('rename-window', ...t, '--', saved.slice(split + 1));
        add('set-option', mode ? '-w' : '-wu', ...t, 'automatic-rename', ...(mode ? [mode] : []));
      }
    }
    if (forward && !live.some(row => row.startsWith(session + ' '))) {
      const [enabled, format] = JSON.parse(forward);
      add('set-option', '-u', ...t, '@pua-forward');
      for (const [option, value] of [['set-titles-string', format], ['set-titles', enabled]])
        add('set-option', ...t, ...(value ? [option, value] : ['-u', option]));
    }
    if (!live.length && focus) {
      add('set-option', '-su', '@pua-focus');
      if (focus === '0') add('set-option', '-s', 'focus-events', 'off');
    }
    if (commands.length) await tmux(...commands);
  }
}
