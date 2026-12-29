import { lookup as systemLookup } from 'node:dns';
import { lookup } from 'node:dns/promises';
import * as http from 'node:http';
import * as https from 'node:https';
import { BlockList } from 'node:net';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { once } from 'node:events';
import { randomUUID } from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { routedEnv } from '../agents/network.js';

const privateNet = new BlockList();
for (const range of ['0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
  '172.16.0.0/12', '192.0.0.0/24', '192.168.0.0/16', '198.18.0.0/15', '224.0.0.0/3']) {
  const [ip, bits] = range.split('/');
  privateNet.addSubnet(ip, Number(bits));
}

function fail(code) {
  throw Object.assign(Error(code), { code });
}

async function webResponse(url, signal, proxyEnv, headers, redirects = 0) {
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || redirects > 4) fail('denied');
  const host = url.hostname.replace(/^\[|\]$/g, '');
  const addresses = await lookup(host, { all: true, order: 'ipv4first' });
  if (addresses.some(({ address, family }) => family === 6 ? !/^[23]/.test(address) : privateNet.check(address))) fail('denied');
  const client = url.protocol === 'https:' ? https : http;
  const response = await new Promise((accept, reject) => {
    client.get(url, {
      agent: new client.Agent({ proxyEnv }), signal,
      headers: { 'User-Agent': 'PUA (+https://github.com/lizuojun04/PUA)', ...headers },
      autoSelectFamily: true,
      lookup: (name, options, done) => {
        if (name !== host) return systemLookup(name, options, done);
        if (options.all) done(null, addresses);
        else done(null, addresses[0].address, addresses[0].family);
      },
    }, accept).on('error', reject);
  });

  if (response.statusCode >= 300 && response.statusCode < 400 && response.headers.location) {
    response.destroy();
    return webResponse(new URL(response.headers.location, url), signal, proxyEnv, headers, redirects + 1);
  }
  if (![200, 206].includes(response.statusCode)) {
    response.destroy();
    if ([401, 403].includes(response.statusCode)) fail('denied');
    if ([404, 410].includes(response.statusCode)) fail('missing');
    fail('network');
  }
  return response;
}

export async function imageResponse(url, signal, env) {
  return webResponse(url, signal, env, { Accept: 'image/*' });
}

export async function viewerRoute(app, signal) {
  const local = app.links.get('');
  if (!local || local.closed) fail('network');
  const route = app.imageRoute;
  const { settings } = await local.call({ op: 'network' });
  if (route) signal = AbortSignal.any([route.controller.signal, signal]);
  signal.throwIfAborted();
  return { signal, env: routedEnv(settings, process.env) };
}

export function workspacePath(app, url) {
  if (/^sandbox:/i.test(url)) return url;
  if (/^file:\/\//i.test(url)) return fileURLToPath(url);
  if (/^[a-z][a-z0-9+.-]*:|^\/\//i.test(url)) fail('denied');
  const name = decodeURIComponent(url.split(/[?#]/)[0]);
  return name.startsWith('~/') ? resolve(app.link.info.home, name.slice(2)) : resolve(app.cwd, name);
}

export async function* fileChunks(link, key, path, stat, signal, offset = 0, end = stat.bytes) {
  while (offset < end) {
    signal.throwIfAborted();
    const page = await link.call({ op: 'workspace', key, action: 'bytes', path, offset, length: Math.min(512 * 1024, end - offset) });
    signal.throwIfAborted();
    if (!page.data || stat.version !== page.version) fail('changed');
    const chunk = Buffer.from(page.data, 'base64');
    if (!chunk.length || chunk.length > end - offset) fail('changed');
    offset += chunk.length;
    yield chunk;
  }
}

export async function videoResponse(app, url, signal) {
  const route = await viewerRoute(app, signal);
  return webResponse(new URL(url), route.signal, route.env, {});
}

export async function mediaStream(app, url, signal) {
  const web = /^https?:/i.test(url);
  const { key, link } = app;
  let env, path, stat;
  if (web) {
    ({ signal, env } = await viewerRoute(app, signal));
  } else {
    if (!key) fail('denied');
    path = workspacePath(app, url);
    stat = await link.call({ op: 'workspace', key, action: 'stat', path });
  }
  signal.throwIfAborted();
  const token = '/' + randomUUID();
  const server = http.createServer((req, res) => {
    if (req.url !== token || req.method !== 'GET') return res.writeHead(404).end();
    const controller = new AbortController();
    res.once('close', () => controller.abort());
    serve(req, res, AbortSignal.any([signal, controller.signal])).catch(() => res.destroy());
  });
  async function serve(req, res, reading) {
    const range = req.headers.range;
    if (web) {
      const incoming = await webResponse(new URL(url), reading, env, range ? { Range: range } : {});
      const headers = {};
      for (const name of ['content-range', 'content-length', 'accept-ranges', 'content-type']) {
        if (incoming.headers[name]) headers[name] = incoming.headers[name];
      }
      res.writeHead(incoming.statusCode, headers);
      return pipeline(incoming, res, { signal: reading });
    }
    const match = range && /^bytes=(\d+)-(\d*)$/.exec(range);
    const offset = match ? Number(match[1]) : 0;
    const end = match?.[2] ? Math.min(+match[2] + 1, stat.bytes) : stat.bytes;
    if (offset >= end) return res.writeHead(416).end();
    if (range) res.setHeader('Content-Range', 'bytes ' + offset + '-' + (end - 1) + '/' + stat.bytes);
    res.writeHead(range ? 206 : 200, { 'Content-Length': end - offset, 'Accept-Ranges': 'bytes' });
    for await (const chunk of fileChunks(link, key, path, stat, reading, offset, end)) {
      if (!res.write(chunk)) await once(res, 'drain', { signal: reading });
    }
    res.end();
  }
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const close = () => { server.close(); server.closeAllConnections(); };
  if (signal.aborted) { close(); signal.throwIfAborted(); }
  signal.addEventListener('abort', close, { once: true });
  return { signal, url: 'http://127.0.0.1:' + server.address().port + token };
}
