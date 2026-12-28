import { lookup as systemLookup } from 'node:dns';
import { lookup } from 'node:dns/promises';
import * as http from 'node:http';
import * as https from 'node:https';
import { BlockList } from 'node:net';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { routedEnv } from '../agents/network.js';

const limit = 8 * 1024 * 1024;
// Auto-loading a model-supplied image must not probe the client's private network.
const privateNet = new BlockList();
for (const range of ['0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
  '172.16.0.0/12', '192.0.0.0/24', '192.168.0.0/16', '198.18.0.0/15', '224.0.0.0/3']) {
  const [ip, bits] = range.split('/');
  privateNet.addSubnet(ip, Number(bits));
}

function fail(code) {
  throw Object.assign(Error(code), { code });
}

export async function webImage(url, signal, proxyEnv, redirects = 0) {
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || redirects > 4) fail('denied');
  const host = url.hostname.replace(/^\[|\]$/g, '');
  const addresses = await lookup(host, { all: true, order: 'ipv4first' });
  if (addresses.some(({ address, family }) => family === 6 ? !/^[23]/.test(address) : privateNet.check(address))) fail('denied');
  const client = url.protocol === 'https:' ? https : http;
  const response = await new Promise((accept, reject) => {
    client.get(url, {
      agent: new client.Agent({ proxyEnv }), signal, headers: { Accept: 'image/*' },
      // Pin the checked answers, keeping both families for Node's connection race.
      autoSelectFamily: true,
      lookup: (name, options, done) => {
        if (name !== host) return systemLookup(name, options, done);
        if (options.all) done(null, addresses);
        else done(null, addresses[0].address, addresses[0].family);
      },
    }, accept).on('error', reject);
  });
  try {
    if (response.statusCode >= 300 && response.statusCode < 400 && response.headers.location) {
      return webImage(new URL(response.headers.location, url), signal, proxyEnv, redirects + 1);
    }
    if ([401, 403].includes(response.statusCode)) fail('denied');
    if ([404, 410].includes(response.statusCode)) fail('missing');
    if (response.statusCode !== 200) fail('network');
    if (!response.headers['content-type']?.startsWith('image/')) fail('decode');
    const chunks = [];
    let size = 0;
    for await (const data of response) {
      size += data.length;
      if (size > limit) fail('too-large');
      chunks.push(data);
    }
    return Buffer.concat(chunks).toString('base64');
  } finally {
    response.destroy();
  }
}

async function workspaceImage(app, path) {
  const key = app.key;
  if (!key) fail('denied');
  const chunks = [];
  let offset = 0, version;
  do {
    const page = await app.call('workspace', { key, action: 'bytes', path, offset, length: 256 * 1024 });
    if (page.bytes > limit) fail('too-large');
    if (offset && version !== page.version) fail('changed');
    version = page.version;
    const bytes = Buffer.from(page.data, 'base64');
    chunks.push(bytes);
    offset += bytes.length;
    if (page.eof) return Buffer.concat(chunks).toString('base64');
    if (!bytes.length) fail('changed');
  } while (offset < limit);
  fail('too-large');
}

async function load(app, url) {
  if (/^sandbox:/i.test(url)) return workspaceImage(app, url);
  if (/^https?:/i.test(url)) {
    // Web previews run on the viewer's machine, even for a remote session.
    const local = app.links.get('');
    const settings = local && !local.closed ? (await local.call({ op: 'network' })).settings : { mode: 'auto' };
    const env = routedEnv(settings, process.env);
    return webImage(new URL(url), AbortSignal.timeout(15000), env);
  }
  if (/^data:image\//i.test(url)) {
    const comma = url.indexOf(',');
    if (comma < 0) fail('decode');
    const data = url.slice(comma + 1);
    const bytes = /;base64$/i.test(url.slice(0, comma)) ? Buffer.from(data, 'base64') : Buffer.from(decodeURIComponent(data));
    if (bytes.length > limit) fail('too-large');
    return bytes.toString('base64');
  }
  if (/^file:\/\//i.test(url)) return workspaceImage(app, fileURLToPath(url));
  if (/^[a-z][a-z0-9+.-]*:|^\/\//i.test(url)) fail('denied');
  const name = decodeURIComponent(url.split(/[?#]/)[0]);
  return workspaceImage(app, name.startsWith('~/') ? resolve(app.link.info.home, name.slice(2)) : resolve(app.cwd, name));
}

function reason(code, web) {
  switch (code) {
    case 'workspace-file/not-found': case 'workspace-file/not-directory': case 'missing': return 'missing';
    case 'workspace-file/not-allowed': case 'workspace-file/outside-workspace': case 'denied': return 'denied';
    case 'ABORT_ERR': case 'ETIMEDOUT': return 'timeout';
    case 'workspace-file/too-large': case 'too-large': return 'too-large';
    case 'decode': case 'changed': return code;
    default: return web ? 'network' : 'read';
  }
}

export async function markdownImage(app, { draft, request, url }) {
  if (draft !== app.id) return;
  let result;
  try {
    result = { base64: await load(app, url) };
  } catch (e) {
    result = { error: reason(e.code, /^https?:/i.test(url)) };
  }
  if (draft === app.id) app.ui.send({ markdownImage: { draft, request, ...result } });
}
