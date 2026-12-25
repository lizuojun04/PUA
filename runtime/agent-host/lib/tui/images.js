import { dimensions } from '../agents/image-input.js';
import { writeFormats } from './clipboard.js';
import { exec } from './config.js';

async function fit(bin, original, limits, budget) {
  const { mediaTypes, maxImageDimension, maxImagePixels } = limits;
  const png = mediaTypes.includes('image/png');
  const jpeg = mediaTypes.includes('image/jpeg');
  if (!png && !jpeg) throw Error('This agent does not accept PNG or JPEG images');
  const format = !jpeg ? 'png' : !png || original.mediaType === 'image/jpeg' ? 'jpeg' : 'auto';
  const task = exec(bin, ['--fit-image', String(maxImageDimension), String(maxImagePixels), String(budget), format], {
    encoding: 'buffer',
    maxBuffer: budget,
  });
  task.child.stdin.on('error', () => {});
  task.child.stdin.end(original.base64, 'base64');
  const { stdout } = await task.catch(() => {
    throw Error(`Cannot fit ${original.name} into the agent's image budget. Remove an image or use a smaller file.`);
  });
  const { mediaType } = dimensions(stdout);
  const name = original.name.replace(/\.[^.]+$/, '') + (mediaType === 'image/png' ? '.png' : '.jpg');
  return { mediaType, name, base64: stdout.toString('base64'), size: stdout.length };
}

export async function prepareImages(images, limits, bin) {
  const result = new Array(images.length);
  const order = images.map((_, i) => i).sort((a, b) => images[a].size - images[b].size);
  let remaining = limits?.maxMessageImageBytes;
  for (const [n, index] of order.entries()) {
    let img = images[index];
    if (limits) {
      const budget = Math.min(limits.maxImageBytes, Math.floor(remaining / (images.length - n)));
      if (
        img.size > budget ||
        Math.max(img.width, img.height) > limits.maxImageDimension ||
        img.width * img.height > limits.maxImagePixels ||
        !limits.mediaTypes.includes(img.mediaType)
      ) {
        img = await fit(bin, img, limits, budget);
      }
      remaining -= img.size;
    }
    result[index] = { mediaType: img.mediaType, base64: img.base64, name: img.name };
  }
  return result;
}

export async function historyImage(app, { draft, imageId, attachment, number }) {
  if (draft !== app.id) return;
  const log = app.log;
  const ref = log.pictures.get(imageId);
  let img;
  if (attachment != null) {
    img = { id: attachment, number, name: ref?.name || 'Image ' + number, loading: true, source: imageId };
    const images = app.images.get(draft) || [];
    images.push(img);
    app.images.set(draft, images);
  }
  let base64;
  if (ref) {
    const pending = (log.loadingImages ??= new Map());
    if (!pending.has(imageId)) {
      const load = app.call('result-image', { imageId }).finally(() => pending.delete(imageId));
      pending.set(imageId, load);
    }
    try {
      const data = await pending.get(imageId);
      if (img) {
        const bytes = Buffer.from(data, 'base64');
        Object.assign(img, dimensions(bytes), { size: bytes.length, base64: data });
      }
      base64 = data;
    } catch (error) {
      if (img) img.error = error.message;
    }
  }
  if (img) {
    if (!app.images.get(draft)?.includes(img)) return;
    img.loading = false;
    img.unavailable = !base64;
  } else if (log !== app.log) return;
  app.ui.send({ historyImage: { draft, imageId, attachment, base64 } });
}

export async function previewImage(app, gallery, selected) {
  gallery = gallery.slice();
  let index = gallery.indexOf(selected), direction = 1;
  let data;
  for (;;) {
    const image = gallery[index];
    if (image.loading) throw Error('Wait for the image to load.');
    if (image.unavailable) throw Error(image.error || 'Image unavailable. Paste it again.');
    try {
      data ??= image.base64 ?? await app.call('result-image', { imageId: image.id });
    } catch (error) {
      if (!['not-found', 'session-deleted', 'ENOENT'].includes(error.code)) throw error;
      gallery.splice(index, 1);
      if (!gallery.length) throw Error('[Image not found]');
      index = (index + (direction < 0 ? -1 : 0) + gallery.length) % gallery.length;
      continue;
    }
    const name = image.name || 'Image';
    const title = gallery.length > 1 ? (index + 1) + '/' + gallery.length + ' · ' + name : name;
    const step = gallery.length > 1 ? await app.ui.view(title, data, 'image', true) : await app.ui.view(title, data, 'image');
    if (step === 'copy') {
      const bytes = Buffer.from(data, 'base64');
      await writeFormats(app, { [dimensions(bytes).mediaType]: bytes }, 'image');
      continue;
    }
    if (!step) return;
    direction = step;
    data = undefined;
    index = (index + step + gallery.length) % gallery.length;
  }
}
