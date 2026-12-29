import { syncNotifications } from './notifications.js';
import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { once } from 'node:events';
import { PROGRAM_ROOT } from '../service/install.js';
import { App } from './app.js';
import { pane, forget, paneFile } from './config.js';
import { WindowTitle } from './window-title.js';

export function renderer() {
  return [
    !import.meta.filename.startsWith(join(PROGRAM_ROOT, 'versions') + '/') && process.env.PUA_TUI_BIN,
    fileURLToPath(new URL('../../../pua-tui/target/release/pua-tui', import.meta.url)),
    fileURLToPath(new URL('../../../pua-tui/target/debug/pua-tui', import.meta.url)),
    join(homedir(), '.pua/bin/pua-tui'),
    join(dirname(process.execPath), '../pua-tools/pua-tui'),
  ].find((p) => p && existsSync(p));
}

export async function terminal(bin, opts, version) {
  const child = spawn(bin, [], { stdio: ['inherit', 'inherit', 'inherit', 'pipe'] });
  const ipc = child.stdio[3];
  const exited = once(child, 'exit');
  const app = new App((data) => {
    if (ipc.writable) ipc.write(JSON.stringify(data) + '\n');
  }, version, bin);
  if (pane || process.env.TERM === 'xterm-kitty' || process.env.KITTY_WINDOW_ID)
    app.windowTitle = new WindowTitle(pane, app.ui.send);
  const lines = createInterface({ input: ipc });
  lines.on('line', (line) => app.input(JSON.parse(line)).catch((e) => app.ui.notice(e.message)));
  ipc.on('error', () => child.kill());
  const end = () => child.kill();
  process.on('SIGTERM', end);
  process.on('SIGHUP', end);
  await app.run(async () => {
    await app.init(opts);
    await app.connection('');
    syncNotifications(app);
  });
  let refreshing = false,
    lastRefresh = Date.now();
  const timer = setInterval(async () => {
    if (refreshing || app.working || !app.link) return;
    if (!app.link.closed && !app.sidebarVisible && Date.now() - lastRefresh < 10000) return;
    lastRefresh = Date.now();
    refreshing = true;
    const link = app.link;
    try {
      if (link.closed) {
        app.header();
        await app.reconnect();
      } else if (app.links.get('')?.closed) {
        await app.connection('');
        syncNotifications(app);
      }
      else await app.refresh();
    } catch (e) {
      if (link === app.link) app.ui.notice(link.closed ? e.message + ' · retrying automatically' : e.message);
    } finally {
      refreshing = false;
    }
  }, 2000);
  try {
    const [code] = await exited;
    if (code) throw Error('TUI exited with status ' + code);
  } finally {
    clearInterval(timer);
    process.off('SIGTERM', end);
    process.off('SIGHUP', end);
    const title = app.windowTitle;
    app.windowTitle = undefined;
    app.playing?.controller.abort();
    app.mediaCopy?.abort();
    for (const link of app.links.values()) link.close();
    await title?.clear();
    if (pane) forget(paneFile(pane));
  }
}
