import { spawn } from 'node:child_process';
import { once } from 'node:events';

// Pass answers through stdin, never through shell arguments or a temporary file.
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
  const env = process.env;
  // Under SSH the destination is the terminal on the user's computer.
  if (!env.SSH_CONNECTION && !env.SSH_TTY && !env.SSH_CLIENT) {
    if (process.platform === 'darwin' && await write(text, 'pbcopy')) return ui.notice('Copied reply');
    if (env.WAYLAND_DISPLAY && await write(text, 'wl-copy', '--type', 'text/plain;charset=utf-8'))
      return ui.notice('Copied reply');
    if (env.DISPLAY && await write(text, 'xclip', '-selection', 'clipboard', '-in'))
      return ui.notice('Copied reply');
  }
  if (env.TMUX && await write(text, 'tmux', 'load-buffer', '-w', '-'))
    return ui.notice('Copied reply via tmux');
  // Only the renderer writes to the terminal, so redraws cannot split an OSC 52 sequence.
  ui.send({ terminalCopy: text, notice: 'Sent reply to terminal clipboard' });
}
