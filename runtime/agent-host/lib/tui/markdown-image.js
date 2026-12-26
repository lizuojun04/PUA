import { lookup } from 'node:dns/promises';
import { get as http } from 'node:http';
import { get as https } from 'node:https';
import { BlockList } from 'node:net';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const limit = 8 * 1024 * 1024;
// Auto-loading a model-supplied image must not probe the client's private network.
const privateNet = new BlockList();
for (const range of ['0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
  '172.16.0.0/12', '192.0.0.0/24', '192.168.0.0/16', '198.18.0.0/15', '224.0.0.0/3']) {
  const [ip, bits] = range.split('/');
  privateNet.addSubnet(ip, Number(bits));
}

async function webImage(url, signal, redirects = 0) {
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || redirects > 4) return;
  const { address, family } = await lookup(url.hostname.replace(/^\[|\]$/g, ''));
  if (family === 6 ? !/^[23]/.test(address) : privateNet.check(address)) return;
  const get = url.protocol === 'https:' ? https : http;
  const response = await new Promise((accept, reject) => {
    get(url, {
      agent: false, signal, family, headers: { Accept: 'image/*' },
      lookup: (_, options, done) => done(null, address, family),
    }, accept).on('error', reject);
  });
  try {
    if (response.statusCode >= 300 && response.statusCode < 400 && response.headers.location) {
      return webImage(new URL(response.headers.location, url), signal, redirects + 1);
    }
    if (response.statusCode !== 200 || !response.headers['content-type']?.startsWith('image/')) return;
    const chunks = [];
    let size = 0;
    for await (const data of response) {
      size += data.length;
      if (size > limit) return;
      chunks.push(data);
    }
    return Buffer.concat(chunks).toString('base64');
  } finally {
    response.destroy();
  }
}

async function sandboxImage(app, path) {
  const key = app.key;
  const chunks = [];
  let offset = 0, version;
  do {
    const page = await app.call('workspace', { key, action: 'bytes', path, offset, length: 256 * 1024 });
    if (page.bytes > limit || (offset && version !== page.version)) return;
    version = page.version;
    const bytes = Buffer.from(page.data, 'base64');
    chunks.push(bytes);
    offset += bytes.length;
    if (page.eof) return Buffer.concat(chunks).toString('base64');
    if (!bytes.length) return;
  } while (offset < limit);
}

async function load(app, url) {
  if (/^sandbox:/i.test(url)) return sandboxImage(app, url);
  if (/^https?:/i.test(url)) return webImage(new URL(url), AbortSignal.timeout(15000));
  if (/^data:image\//i.test(url)) {
    const comma = url.indexOf(',');
    if (comma < 0) return;
    const data = url.slice(comma + 1);
    const bytes = /;base64$/i.test(url.slice(0, comma)) ? Buffer.from(data, 'base64') : Buffer.from(decodeURIComponent(data));
    if (bytes.length <= limit) return bytes.toString('base64');
    return;
  }
  if (/^file:\/\//i.test(url)) return app.call('read', { path: fileURLToPath(url), image: true });
  if (/^[a-z][a-z0-9+.-]*:|^\/\//i.test(url)) return;
  const name = decodeURIComponent(url.split(/[?#]/)[0]);
  const path = name.startsWith('~/') ? name : resolve(app.cwd, name);
  return app.call('read', { path, image: true });
}

export async function markdownImage(app, { draft, request, url }) {
  if (draft !== app.id) return;
  const base64 = await load(app, url).catch(() => undefined);
  if (draft === app.id) app.ui.send({ markdownImage: { draft, request, base64 } });
}
