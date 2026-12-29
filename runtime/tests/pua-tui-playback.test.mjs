import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtemp, copyFile, rm, symlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import test from 'node:test';
import { workspaceFiles } from '../agent-host/lib/agents/workspace.js';
import { mediaStream } from '../agent-host/lib/tui/media-source.js';
import { markdownImage } from '../agent-host/lib/tui/markdown-image.js';
import { playback } from '../agent-host/lib/tui/playback.js';

const gif = new URL('../../app/test/wallpaper/fixtures/two_frames.gif', import.meta.url);
const skip = spawnSync('ffmpeg', ['-version']).status !== 0 && 'FFmpeg not installed';

async function workspace(t) {
  const cwd = await mkdtemp(join(tmpdir(), 'pua-media-'));
  t.after(() => rm(cwd, { recursive: true, force: true }));
  await copyFile(gif, join(cwd, 'loop.gif'));
  return cwd;
}

for (const base of ['bridge/pua-bridge', 'agent-host']) {
  test(base + ' extracts a static poster across projects and rejects playlists', { skip }, async t => {
    const cwd = await workspace(t);
    const { workspaceFiles } = await import('../' + base + '/lib/agents/workspace.js');
    const poster = path => workspaceFiles(cwd, { action: 'poster', path });
    const answer = await poster('loop.gif');
    assert.equal(Buffer.from(answer.data, 'base64').toString('ascii', 1, 4), 'PNG');
    await symlink(gif, join(cwd, 'outside.gif'));
    assert.equal((await poster('outside.gif')).data, answer.data);
    await writeFile(join(cwd, 'clip.mp4'), '#EXTM3U\n#EXTINF:1\nloop.gif');
    await assert.rejects(poster('clip.mp4'), { code: 'workspace-file/decode' });
  });
}

test('only playback reads the selected file and an explicit seek reads just that range', async t => {
  const cwd = await workspace(t);
  const requests = [];
  const link = { call: req => { requests.push(req); return workspaceFiles(cwd, req); } };
  const controller = new AbortController();
  t.after(() => controller.abort());
  const stream = await mediaStream({ key: 'original', cwd, link }, 'loop.gif', controller.signal);
  const res = await fetch(stream.url, { headers: { Range: 'bytes=5-34' } });
  assert.equal(res.status, 206);
  assert.equal((await res.arrayBuffer()).byteLength, 30);
  assert.deepEqual(requests.map(r => r.action), ['stat', 'bytes']);
  assert.equal(requests.at(-1).offset, 5);
  assert.equal(requests.at(-1).length, 30);
  assert.equal(requests.at(-1).key, 'original');
  assert.equal((await fetch(stream.url + '/different')).status, 404);
  controller.abort();
  await assert.rejects(fetch(stream.url));
});

test('a remote movie is still until opened, plays, pauses, seeks, and stops on a switch', { skip, timeout: 12000 }, async t => {
  const cwd = await workspace(t);
  execFileSync('ffmpeg', ['-v', 'error', '-stream_loop', '-1', '-i', join(cwd, 'loop.gif'), '-t', '7', '-c:v', 'mpeg4', join(cwd, 'movie.mp4')]);
  const ops = [], events = [];
  const link = { call: (req, size) => { ops.push(req.action); return workspaceFiles(cwd, req, undefined, size); } };
  const app = { cwd, key: 'test', id: 'draft', link, call: (_, args, size) => link.call(args, size), ui: { send: m => events.push(m) } };
  const play = { draft: app.id, request: 4, op: 'play', url: 'movie.mp4', offset: 0 };
  const command = (op, request = 4) => playback(app, { op, request });
  t.after(() => app.playing?.controller.abort());
  await markdownImage(app, play);
  assert.deepEqual(ops, ['poster']);
  const { width, height } = events.shift().markdownImage;
  const cover = Buffer.from(events[0].markdownImage.base64, 'base64');
  assert.deepEqual([width, height], [cover.readUInt32BE(16), cover.readUInt32BE(20)]);
  assert.ok(events.shift().markdownImage.durationMs >= 6900);
  async function frame(request) {
    while (!events.length) await wait(10);
    const { playback: data } = events.shift();
    assert.equal(data.request, request);
    assert.ok(data.png, data.error);
    return data;
  }
  playback(app, play);
  const first = await frame(4);
  playback(app, { op: 'pause', request: 4, paused: true });
  command('shown');
  await wait(240);
  assert.equal(events.length, 0);
  playback(app, { op: 'pause', request: 4, paused: false });
  assert.ok((await frame(4)).position > first.position);
  playback(app, { ...play, request: 5, offset: 5000 });
  assert.equal((await frame(5)).position, 5000);
  playback(app, { ...play, request: 6, url: 'loop.gif', gif: true });
  const images = new Set();
  for (let i = 0; i < 7; i++) {
    images.add((await frame(6)).png);
    command('shown', 6);
  }
  assert.ok(images.size > 1);
  command('stop', 6);
  await wait(200);
  assert.equal(app.playing, null);
});
