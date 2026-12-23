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
