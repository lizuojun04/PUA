import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { basename } from 'node:path';
import { pathToFileURL } from 'node:url';
import { dimensions } from '../agents/image-input.js';
import { sandboxPath } from '../agents/sandbox-links.js';
import { copyText, writeFormats } from './clipboard.js';
import { exec } from './config.js';
import { imageBytes } from './markdown-image.js';
import { workspacePath } from './media-source.js';
import { videoFile } from './video-copy.js';

function source(app, url) {
  return /^(https?:|data:image\/)/i.test(url) ? url : sandboxPath(url) ?? workspacePath(app, url);
}

function filename(url, fallback) {
  if (/^data:/i.test(url)) return fallback;
  const name = basename(decodeURIComponent(url.split(/[?#]/)[0]));
  return name && !/^(\.|\.\.)$|[\x00-\x1f\x7f]/.test(name) ? name : fallback;
}

function imageMime(bytes) {
  if (bytes.subarray(0, 2).toString() === 'BM') return 'image/bmp';
  if (bytes.length >= 6 && bytes.readUInt32LE(0) === 65536) return 'image/x-icon';
  if (/<svg[\s>]/i.test(bytes.toString('utf8', 0, 4096))) return 'image/svg+xml';
  return dimensions(bytes).mediaType;
}

async function offerImage(bin, kind, name, data) {
  // The selection owner must survive the TUI. Its temporary file is removed
  // when another application acquires the Wayland selection.
  const child = spawn(bin, ['--media-clipboard', kind, name],
    { stdio: ['pipe', 'pipe', 'ignore'], detached: true });
  child.stdin.on('error', () => {});
  child.stdin.end(data);
  try {
    const ready = await Promise.race([once(child.stdout, 'data'), once(child, 'close')]);
    if (ready[0]?.toString().trim() !== 'ready') throw Error('Wayland clipboard unavailable');
  } finally {
    child.stdout.destroy();
    child.unref();
  }
}

export async function copyMedia(app, { draft, op, url, data, name, video }) {
  if (draft !== app.id) return;
  const { ui, link, generation } = app;
  app.mediaCopy?.abort();
  const controller = app.mediaCopy = new AbortController();
  const current = () => !controller.signal.aborted && draft === app.id && link === app.link && generation === app.generation;
  try {
    if (op === 'path') {
      ui.notice(await copyText(ui, source(app, url), /^https?:/i.test(url) ? 'URL' : 'path'));
      return;
    }
    const env = process.env;
    const desktop = !env.SSH_CONNECTION && !env.SSH_CLIENT && !env.SSH_TTY && (env.WAYLAND_DISPLAY || env.DISPLAY);
    if (video) {
      if (!desktop) throw Error('Video file copy needs a local PUA desktop · c path · Y frame');
      ui.notice('Copying video…');
      const path = await videoFile(app, url, filename(url, 'video.mp4'), controller.signal);
      if (current()) await writeFormats(app, { 'text/uri-list': pathToFileURL(path).href + '\r\n' }, 'video reference', true);
      return;
    }

    const original = op === 'original';
    const label = original ? 'original' : name === 'frame.png' || op === 'raster' ? 'frame' : 'PNG';
    ui.notice('Copying ' + label + '…');
    let bytes = op === 'png' ? Buffer.from(data, 'base64')
      : await imageBytes(app, url, undefined, 128 * 1024 * 1024, controller.signal);
    if (!current()) return;
    if (op === 'raster') {
      const task = exec(app.renderer, ['--media-clipboard', 'raster'], {
        encoding: 'buffer', maxBuffer: 128 * 1024 * 1024, signal: controller.signal,
      });
      task.child.stdin.on('error', () => {});
      task.child.stdin.end(bytes);
      bytes = (await task).stdout;
      name = 'frame.png';
    }
    if (!current()) return;
    const mime = original ? imageMime(bytes) : 'image/png';
    if (original) name = filename(url, 'image.' + mime.split('/')[1].split('+')[0]);
    if (desktop && env.WAYLAND_DISPLAY) {
      await offerImage(app.renderer, original ? 'original' : 'png', name, bytes);
      ui.notice('Copied ' + label);
    } else {
      await writeFormats(app, { [mime]: bytes }, label);
    }
  } catch (error) {
    if (current()) ui.notice('Copy failed · ' + error.message);
  } finally {
    if (app.mediaCopy === controller) app.mediaCopy = undefined;
  }
}
