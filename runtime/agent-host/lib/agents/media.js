import { spawn } from 'node:child_process';
import { AgentError } from './errors.js';
import { dimensions } from './image-input.js';

// A partial JPEG header may end before SOF. The renderer measures again
// during decode, including formats such as SVG that need a layout pass.
export function imageSize(bytes) {
  try {
    const { width, height } = dimensions(bytes);
    return { width, height };
  } catch (err) {
    if (err.code !== 'bad-image') throw err;
  }
}

export const mediaType = path => /\.gif$/i.test(path) ? 'gif'
  : /\.(mp4|m4v|mov|webm|mkv|avi|3gp)$/i.test(path) ? 'video' : null;

export const fps = 12;

export function decoder(input, { poster, offset = 0, gif, signal, blocks, onSize }) {
  const file = typeof input === 'number';
  const [w, h] = poster ? [480, 320] : blocks ? [160, 96] : [880, 540];
  const scale = 'scale=min(iw\\,' + w + '):min(ih\\,' + h + '):force_original_aspect_ratio=decrease';
  const args = ['-nostdin', '-hide_banner', '-nostats', '-loglevel', 'info', '-threads', '2', '-filter_threads', '1',
    '-protocol_whitelist', file ? 'file' : 'http,tcp', '-format_whitelist', 'gif,mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi',
    ...(!poster && gif ? ['-stream_loop', '-1'] : []),
    ...(offset ? ['-ss', String(offset / 1000)] : []),
    '-i', file ? '/proc/self/fd/3' : input, '-map', '0:v:0', '-an', '-sn', '-dn',
    '-vf', (poster ? '' : 'fps=' + fps + ',') + scale, ...(poster ? ['-frames:v', '1'] : []),
    '-threads', '1', '-f', 'image2pipe', '-c:v', 'png', '-compression_level', '2', 'pipe:1'];
  const proc = spawn('ffmpeg', args, {
    signal, killSignal: 'SIGKILL', stdio: ['ignore', 'pipe', 'pipe', ...(file ? [input] : [])],
    env: { PATH: process.env.PATH, LC_ALL: 'C' },
  });
  let log = '';
  proc.stderr.on('data', chunk => {
    if (log.length > 16384 || (proc.durationMs && !onSize)) return;
    log += chunk;
    const m = log.match(/Duration: (\d+):(\d+):([\d.]+)/);
    if (m) proc.durationMs = Math.round((+m[1] * 3600 + +m[2] * 60 + +m[3]) * 1000);
    if (onSize) {
      // Use the output stream so the reservation includes rotation and scaling.
      const size = log.match(/Output #0, image2pipe,[\s\S]*?Video: png,[^\r\n]*?\b(\d+)x(\d+)\b/);
      if (size) {
        onSize({ width: +size[1], height: +size[2] });
        onSize = undefined;
      }
    }
  });
  proc.done = new Promise(resolve => {
    proc.on('error', err => resolve(err.code));
    proc.on('close', code => resolve(code));
  });
  return proc;
}

export async function mediaPoster(input, signal, onSize) {
  const deadline = AbortSignal.timeout(15000);
  const proc = decoder(input, { poster: true, onSize, signal: signal ? AbortSignal.any([deadline, signal]) : deadline });
  const chunks = [];
  for await (const data of proc.stdout) chunks.push(data);
  const code = await proc.done;
  if (code !== 0 || !chunks.length) {
    const reason = code === 'ENOENT' ? 'decoder-unavailable' : deadline.aborted ? 'timeout' : 'decode';
    throw new AgentError('workspace-file/' + reason, reason);
  }
  return { data: Buffer.concat(chunks).toString('base64'), durationMs: proc.durationMs };
}
