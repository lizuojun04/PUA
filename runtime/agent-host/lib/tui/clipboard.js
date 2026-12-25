import { spawn } from 'node:child_process';
import { once } from 'node:events';

async function write(text, command, ...args) {
  const child = spawn(command, args, { stdio: ['pipe', 'ignore', 'ignore'] });
  const sent = new Promise((resolve, reject) => {
    child.stdin.on('error', reject);
    child.stdin.end(text, resolve);
  });
  try {
    const [[code]] = await Promise.all([once(child, 'close'), sent]);
    return code === 0;
  } catch {
    return false;
  }
}

export async function copyReply({ log, ui }, prompt) {
  const text = log.reply(prompt);
  if (!text) return ui.notice(prompt === undefined ? 'No reply to copy' : 'No reply for this prompt');
  ui.notice(await copyText(ui, text, 'reply'));
}

export async function copyText(ui, text, label) {
  const env = process.env;
  if (!env.SSH_CONNECTION && !env.SSH_TTY && !env.SSH_CLIENT) {
    if (process.platform === 'darwin' && await write(text, 'pbcopy')) return 'Copied ' + label;
    if (env.WAYLAND_DISPLAY && await write(text, 'wl-copy', '--type', 'text/plain;charset=utf-8'))
      return 'Copied ' + label;
    if (env.DISPLAY && await write(text, 'xclip', '-selection', 'clipboard', '-in'))
      return 'Copied ' + label;
  }
  if (env.TMUX && await write(text, 'tmux', 'load-buffer', '-w', '-'))
    return 'Copied ' + label + ' via tmux';
  ui.send({ terminalCopy: text });
  return 'Sent ' + label + ' to terminal clipboard';
}

export async function writeFormats(app, formats, label) {
  const { ui } = app;
  if (app.notificationView?.terminal) {
    const data = Object.fromEntries(Object.entries(formats).map(([mime, content]) => [mime, Buffer.from(content).toString('base64')]));
    const { error } = await ui.ask({ clipboard: true, write: data });
    if (error) throw Error(error);
    return ui.notice('Copied ' + label);
  }
  const [mime, content] = Object.entries(formats)[0];
  const env = process.env;
  if (!env.SSH_CONNECTION && !env.SSH_TTY && !env.SSH_CLIENT) {
    const ok = env.WAYLAND_DISPLAY ? await write(content, 'wl-copy', '--type', mime)
      : env.DISPLAY && await write(content, 'xclip', '-selection', 'clipboard', '-in', '-t', mime);
    if (ok) return ui.notice('Copied ' + label + (formats['text/plain'] ? ' for PUA' : ''));
  }
  throw Error('Image copy requires a desktop clipboard or Kitty with terminal passthrough.');
}
