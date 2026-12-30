import { spawn } from 'node:child_process';
import { setTimeout as wait } from 'node:timers/promises';
import { option } from './ui.js';

export async function panelVoice(ui, call, launch = spawn) {
  await ui.confirm('Start voice', 'Send microphone audio from this terminal machine to the selected conversation?');
  const args = ['--rate', '24000', '--channels', '1', '--format', 's16', '-'];
  let input, output, end, active = true;
  const finished = new Promise(resolve => { end = resolve; });
  const stop = reason => { active = false; end(reason); };
  const fail = () => stop('Microphone or playback unavailable. Check PipeWire and pw-cat.');
  const menu = ui.choose('Voice · connecting', [option('Stop', true)]);
  menu.then(() => stop(), () => stop());
  async function exchange() {
    let buffer = [];
    while (active) {
      const voice = Buffer.concat(buffer).toString('base64');
      buffer = [];
      const timer = setTimeout(() => stop('Voice connection timed out'), 10000).unref();
      let frame;
      try { frame = await call({ voice }); }
      finally { clearTimeout(timer); }
      if (!active) return;
      if (frame.ended) return stop(frame.ended);
      if (frame.ready && !input) {
        input = launch('pw-cat', ['--record', ...args], { stdio:['ignore','pipe','ignore'] });
        output = launch('pw-cat', ['--playback', ...args], { stdio:['pipe','ignore','ignore'] });
        for (const proc of [input, output]) proc.on('error', fail).on('exit', fail);
        input.stdout.on('data', bytes => buffer.push(bytes)).on('error', fail);
        output.stdin.on('error', fail);
        ui.notice('Microphone on · Enter or Esc to stop');
      }
      for (const chunk of frame.output) output.stdin.write(Buffer.from(chunk,'base64'));
      await wait(frame.ready ? 60 : 150);
    }
  }
  void exchange().catch(e => stop(e.message));
  try {
    const reason = await finished;
    if (reason) ui.notice(reason);
  } finally {
    active = false;
    input?.kill();
    output?.kill();
    ui.dismiss();
  }
}
