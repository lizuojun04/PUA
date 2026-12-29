import assert from 'node:assert/strict';
import { once } from 'node:events';
import { copyFile, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { App } from '../agent-host/lib/tui/app.js';
import { videoFile } from '../agent-host/lib/tui/video-copy.js';

const gif = new URL('../../app/test/wallpaper/fixtures/two_frames.gif', import.meta.url);
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRJoAAAAASUVORK5CYII=', 'base64');

async function fixture(t) {
  const cwd = await mkdtemp(join(tmpdir(), 'pua-copy-'));
  t.after(() => rm(cwd, { recursive: true, force: true }));
  const env = { XDG_CACHE_HOME: cwd, SSH_CONNECTION: 'remote', TMUX: '' };
  for (const [key, value] of Object.entries(env)) {
    const old = process.env[key];
    t.after(() => old === undefined ? delete process.env[key] : process.env[key] = old);
    process.env[key] = value;
  }
  const events = [], requests = [];
  const app = new App(frame => events.push(frame), 'test');
  const hub = { workspaceRoot: async key => { assert.equal(key, 'session'); return cwd; }, sandboxFiles: () => new Set() };
  app.cwd = cwd;
  app.key = 'session';
  app.link = { alias: 'other', call(req, _, onProgress) {
    requests.push(req);
    const id = String(requests.length);
    const commands = createAgentCommands(hub, { push(frame) {
      assert.equal(frame.op, 'media-size');
      assert.equal(frame.requestId, id);
      onProgress(frame);
    } });
    return commands[req.op]({ id, ...req });
  } };
  app.notificationView = { terminal: true };
  app.ui.ask = async data => { events.push(data); return {}; };
  const send = args => app.input({ draft: app.id, action: 'copyMedia', ...args });
  return { app, cwd, send, events, requests };
}

test('workspace dimensions arrive before bytes without a second RPC and respect versions and session access', async t => {
  const { cwd, send, events, requests } = await fixture(t);
  const picture = join(cwd, 'large.png');
  const bytes = Buffer.concat([png, Buffer.alloc(300000)]);
  const load = (request, url = 'large.png') => send({ action: 'markdownImage', url, request });
  for (const width of [1, 1, 87]) {
    if (!requests.length || width !== 1) {
      bytes.writeUInt32BE(width, 16);
      await writeFile(picture, bytes);
    }
    await load(width);
    assert.deepEqual(requests.splice(0).map(r => [r.offset, r.measure]), [[0, true], [262144, undefined]]);
    const [size, data] = events.splice(0).map(e => e.markdownImage);
    assert.deepEqual([size.request, size.width, size.height], [width, width, 1]);
    assert.deepEqual(Buffer.from(data.base64, 'base64'), bytes);
  }
  await load(42, 'sandbox:/mnt/data/private.png');
  assert.deepEqual(events.map(e => e.markdownImage.error), ['denied']);
});

test('remote GIF originals, PNG frames and decoded paths use the viewer terminal, never remote video URIs', async t => {
  const { send, cwd, events, requests } = await fixture(t);
  await copyFile(gif, join(cwd, 'a #.gif'));
  const url = 'a%20%23.gif';
  await send({ op: 'original', url });
  await send({ op: 'png', name: 'frame.png', data: png.toString('base64') });
  await send({ op: 'path', url });
  await send({ op: 'path', url: 'sandbox:/mnt/data/a%20b.jpg' });
  await send({ op: 'original', video: true, url: 'movie.mp4' });
  const writes = events.filter(e => e.write);
  assert.deepEqual(writes.map(e => e.write), [{ 'image/gif': await readFile(gif, 'base64') }, { 'image/png': png.toString('base64') }]);
  assert.deepEqual(events.filter(e => e.terminalCopy).map(e => e.terminalCopy), [join(cwd, 'a #.gif'), '/mnt/data/a b.jpg']);
  assert.match(events.at(-1).notice, /local PUA desktop/);
  assert.deepEqual(requests.map(r => r.action), ['bytes']);
});

test('an in-flight media transfer cannot overwrite a newer path, formula or code block', async t => {
  const { app, send, events } = await fixture(t);
  const url = 'https://example.org/a.gif?x=1';
  for (const next of [{ op: 'path', url }, { action: 'copyFormula', text: 'x=2' }, { action: 'copyBlock', text: 'a-->b' }]) {
    const page = Promise.withResolvers();
    let calls = 0;
    app.link.call = () => { calls++; return page.promise; };
    const first = send({ op: 'original', url: 'stale.gif' });
    await send(next);
    page.resolve({ data: png.toString('base64'), eof: false, bytes: 200 });
    await first;
    assert.equal(calls, 1);
  }
  assert.equal(events.some(e => e.write), false);
  assert.deepEqual(events.filter(e => e.terminalCopy).map(e => e.terminalCopy), [url, 'x=2', 'a-->b']);
});

test('local videos use a reference, remote videos stream once per version and reject partial or oversized transfers', async t => {
  const { cwd, app, requests } = await fixture(t);
  const movie = join(cwd, 'test.mp4');
  const bytes = Buffer.alloc(610000, 47);
  await writeFile(movie, bytes);
  const copy = () => videoFile(app, 'test.mp4', 'test.mp4', new AbortController().signal);
  app.links.set('', app.link);
  assert.equal(await copy(), movie);
  assert.deepEqual(requests.splice(0).map(r => r.action), ['stat']);
  app.links.delete('');
  const file = await copy();
  assert.notEqual(file, movie);
  assert.deepEqual(await readFile(file), bytes);
  assert.equal(await copy(), file);
  assert.deepEqual(requests.map(r => r.action), ['stat', 'bytes', 'bytes', 'stat']);
  await writeFile(file, 'truncated');
  assert.equal(await copy(), file);
  assert.deepEqual(await readFile(file), bytes);
  await writeFile(movie, 'changed');
  const next = await copy();
  assert.notEqual(next, file);
  assert.equal(await readFile(next, 'utf8'), 'changed');
  app.link.call = async r => r.action === 'stat' ? { version: 'v1', bytes: 3 } : { version: 'v2', data: 'YWJj' };
  await assert.rejects(copy(), { code: 'changed' });
  app.link.call = async () => ({ bytes: 257 * 1024 * 1024 });
  await assert.rejects(copy(), /256 MiB/);
  assert.equal((await readdir(join(cwd, 'pua/clipboard'))).length, 2);
});

test('web previews and originals use only viewer network settings, with progressive measurement', async t => {
  const { app, events, send, requests } = await fixture(t);
  const seen = [];
  const host = 'http://192.0.2.1/';
  const server = createServer((req, res) => {
    seen.push(req.url);
    if (req.url.endsWith('.mp4')) return res.writeHead(200, { 'Content-Type': 'video/mp4' }).end('movie');
    res.writeHead(200, { 'Content-Type': 'image/png' }).end(png);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  app.links.set('', { call: async () => ({ settings: { mode: 'manual', httpProxy: 'http://127.0.0.1:' + server.address().port } }) });
  const url = host + 'a.png';
  await send({ action: 'markdownImage', url, request: 7 });
  assert.equal(events[0].markdownImage.width, 1);
  assert.equal(events[1].markdownImage.base64, png.toString('base64'));
  await send({ op: 'original', url });
  assert.deepEqual(events.find(e => e.write).write, { 'image/png': png.toString('base64') });
  const video = await videoFile(app, host + 'a.mp4', 'a.mp4', new AbortController().signal);
  assert.equal(await readFile(video, 'utf8'), 'movie');
  assert.deepEqual(seen, [url, url, host + 'a.mp4']);
  assert.deepEqual(requests, []);
});
