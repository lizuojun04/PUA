import { imageSize, mediaPoster, mediaType } from '../agents/media.js';
import { imageResponse, mediaStream, viewerRoute, workspacePath } from './media-source.js';

const limit = 8 * 1024 * 1024;
function fail(code) {
  throw Object.assign(Error(code), { code });
}

export async function webImage(url, signal, proxyEnv, onSize, budget = limit) {
  const response = await imageResponse(url, signal, proxyEnv);
  try {
    if (response.statusCode !== 200) fail('network');
    if (!response.headers['content-type']?.startsWith('image/')) fail('decode');
    const chunks = [];
    let size = 0, probeAt = 33;
    for await (const data of response) {
      size += data.length;
      if (size > budget) fail('too-large');
      chunks.push(data);
      if (onSize && size >= probeAt) {
        const header = imageSize(chunks.length === 1 ? data : Buffer.concat(chunks, Math.min(size, 65536)));
        if (header) onSize(header);
        if (header || size >= 65536) onSize = undefined;
        probeAt = Math.min(size * 2, 65536);
      }
    }
    return chunks.length === 1 ? chunks[0] : Buffer.concat(chunks, size);
  } finally {
    response.destroy();
  }
}

async function workspaceImage(app, path, onSize, budget, signal) {
  const { key, link } = app;
  if (!key) fail('denied');
  const chunks = [];
  let offset = 0, version;
  do {
    if (key !== app.key || link !== app.link) fail('changed');
    const measure = !offset && onSize;
    const page = await app.call('workspace', {
      key, action: 'bytes', path, offset, length: 256 * 1024, ...(measure && { measure: true }),
    }, measure || undefined);
    signal?.throwIfAborted();
    if (page.bytes > budget) fail('too-large');
    if (offset && version !== page.version) fail('changed');
    version = page.version;
    const bytes = Buffer.from(page.data, 'base64');
    chunks.push(bytes);
    offset += bytes.length;
    if (page.eof) return chunks.length === 1 ? bytes : Buffer.concat(chunks, offset);
    if (!bytes.length) fail('changed');
  } while (offset < budget);
  fail('too-large');
}

export function syncImageRoute(app, link, network) {
  if (link !== app.links.get('') || !network) return;
  const previous = app.imageRoute;
  if (previous?.link === link && previous.revision === network.revision) return;
  previous?.controller.abort();
  app.imageRoute = { link, revision: network.revision, controller: new AbortController() };
  if (previous || app.link?.alias) app.ui.send({ mediaChanges: { web: true } });
}

export async function imageBytes(app, url, onSize, budget = limit, signal) {
  if (/^https?:/i.test(url)) {
    const deadline = AbortSignal.timeout(15000);
    const route = await viewerRoute(app, signal ? AbortSignal.any([signal, deadline]) : deadline);
    return webImage(new URL(url), route.signal, route.env, onSize, budget);
  }
  if (/^data:image\//i.test(url)) {
    const comma = url.indexOf(',');
    if (comma < 0) fail('decode');
    const data = url.slice(comma + 1);
    const bytes = /;base64$/i.test(url.slice(0, comma)) ? Buffer.from(data, 'base64') : Buffer.from(decodeURIComponent(data));
    if (bytes.length > budget) fail('too-large');
    return bytes;
  }
  return workspaceImage(app, workspacePath(app, url), onSize, budget, signal);
}

async function poster(app, url, type, onSize) {
  let result;
  if (/^https?:/i.test(url)) {
    const controller = new AbortController();
    try {
      const source = await mediaStream(app, url, controller.signal);
      result = await mediaPoster(source.url, source.signal, onSize);
    } finally { controller.abort(); }
  } else {
    result = await app.call('workspace', { key: app.key, action: 'poster', path: workspacePath(app, url), measure: true }, onSize);
  }
  return { base64: result.data, durationMs: result.durationMs, type };
}

function reason(code, web) {
  switch (code) {
    case 'workspace-file/not-found': case 'workspace-file/not-directory': case 'missing': return 'missing';
    case 'workspace-file/not-allowed': case 'workspace-file/outside-workspace': case 'denied': return 'denied';
    case 'ABORT_ERR': case 'ETIMEDOUT': return 'timeout';
    case 'workspace-file/too-large': case 'too-large': return 'too-large';
    case 'workspace-file/decoder-unavailable': return 'decoder-unavailable';
    case 'workspace-file/timeout': return 'timeout';
    case 'workspace-file/decode': return 'decode';
    case 'decode': case 'changed': return code;
    default: return web ? 'network' : 'read';
  }
}

export async function markdownImage(app, { draft, request, url }) {
  if (draft !== app.id) return;
  const link = app.link;
  const send = result => {
    if (draft === app.id && link === app.link) app.ui.send({ markdownImage: { draft, request, ...result } });
  };
  const onSize = ({ width, height }) => send({ width, height });
  let result;
  try {
    const type = !/^data:/i.test(url) && mediaType(decodeURIComponent(url.split(/[?#]/)[0]));
    result = type ? await poster(app, url, type, onSize)
      : { base64: (await imageBytes(app, url, onSize)).toString('base64') };
  } catch (e) {
    result = { error: reason(e.code, /^https?:/i.test(url)) };
  }
  send(result);
}
