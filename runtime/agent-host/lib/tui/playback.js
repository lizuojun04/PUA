import { setTimeout as sleep } from 'node:timers/promises';
import { decoder, fps } from '../agents/media.js';
import { mediaStream } from './media-source.js';

// The fixed PNG end chunk includes the length and CRC, independent of how
// the OS fragments stdout. Consume at most one unacknowledged frame.
const end = Buffer.from('0000000049454e44ae426082', 'hex');
async function* frames(stream) {
  let rest = Buffer.alloc(0);
  for await (const chunk of stream) {
    rest = rest.length ? Buffer.concat([rest, chunk]) : chunk;
    let i;
    while ((i = rest.indexOf(end)) !== -1) {
      yield rest.subarray(0, i + end.length);
      rest = rest.subarray(i + end.length);
    }
  }
}

export function playback(app, event) {
  const { draft, request, op } = event;
  const current = app.playing;
  if (op !== 'play') {
    if (!current || request !== current.request) return;
    if (op === 'stop') current.controller.abort();
    if (op === 'pause') current.paused = event.paused;
    current.wake?.();
    return;
  }
  if (draft !== app.id) return;
  current?.controller.abort();
  const session = { request, controller: new AbortController(), paused: event.paused };
  app.playing = session;
  const send = data => {
    if (app.playing === session && app.id === draft) app.ui.send({ playback: { request, ...data } });
  };
  run(app, session, event, send).catch(() => {
    if (!session.controller.signal.aborted) send({ error: 'Playback failed' });
  }).finally(() => {
    session.controller.abort();
    if (app.playing === session) app.playing = null;
  });
}

async function run(app, session, { url, offset, gif, blocks }, send) {
  const { signal, url: input } = await mediaStream(app, url, session.controller.signal);
  const proc = decoder(input, { signal, offset, gif, blocks });
  signal.addEventListener('abort', () => session.wake?.(), { once: true });
  let frame = 0;
  let next = performance.now();
  const wait = () => new Promise(resolve => { session.wake = resolve; });
  for await (const png of frames(proc.stdout)) {
    if (signal.aborted) return;
    while (frame && session.paused && !signal.aborted) await wait();
    signal.throwIfAborted();
    const delay = next - performance.now();
    if (delay > 0) await sleep(delay, null, { signal });
    next = performance.now() + 1000 / fps;
    const elapsed = offset + Math.round(frame++ * 1000 / fps);
    const duration = proc.durationMs;
    const position = gif && duration ? elapsed % duration : elapsed;
    const shown = wait();
    send({ png: png.toString('base64'), position, duration });
    await shown;
  }
  const code = await proc.done;
  if (signal.aborted) return;
  if (!frame || code !== 0) send({ error: code === 'ENOENT' ? 'FFmpeg unavailable' : 'Playback failed' });
  else send({ ended: true });
}
