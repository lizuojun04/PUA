import { stripVTControlCharacters } from 'node:util';

const frames = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'];

// Keep stdout available for the command on the far side of an SSH connection.
export async function deployment(alias, run, output = process.stderr) {
  const tty = output.isTTY && process.env.TERM !== 'dumb';
  const color = (code, text) => tty && !process.env.NO_COLOR ? `\x1b[${code}m${text}\x1b[0m` : text;
  let current, started, timer, frame = 0;
  const elapsed = () => ((performance.now() - started) / 1000).toFixed(1) + 's';
  function line(icon, done) {
    let text = `${icon} ${current} · ${elapsed()}`;
    if (tty) {
      // Keep subsequent frames on the same line in a narrow terminal.
      if (output.columns && stripVTControlCharacters(text).length >= output.columns) {
        text = stripVTControlCharacters(text).slice(0, output.columns - 1);
      }
      text = '\r\x1b[2K' + text;
    }
    output.write(text + (done ? '\n' : ''));
  }
  function finish(ok = true) {
    if (!current) return;
    clearInterval(timer);
    line(ok ? color(32, '✓') : color(31, '✗'), true);
    current = undefined;
  }
  function step(label) {
    finish();
    current = label;
    started = performance.now();
    if (!tty) return output.write('… ' + current + '\n');
    const draw = () => line(color(36, frames[frame++ % frames.length]));
    draw();
    timer = setInterval(draw, 50);
  }
  output.write('PUA · ' + alias + '\n');
  try {
    const result = await run(step, finish);
    finish();
    return result;
  } catch (error) {
    finish(false);
    throw error;
  }
}
