import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
import { agyHistory } from '../agent-host/lib/agents/agy-history.js';
import { agyHistory as mobileHistory } from '../bridge/pua-bridge/lib/agents/agy-history.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';

const replay = [1, 2].flatMap(turn => [
  { type: 'turn.start', turn, time: 90000 },
  { type: 'user.message', turn, time: 90000, text: 'hello', images: [{ id: 'pic' + turn }] },
  { type: 'assistant.message', turn, time: 90000, text: 'reply' },
  { type: 'turn.end', turn, time: 90000 },
]);

test('Antigravity restores two turns independently of ACP replay time and ignores incomplete history', async t => {
  const home = mkdtempSync(join(tmpdir(), 'agy-times-'));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const dir = join(home, '.gemini', 'antigravity-cli', 'conversations');
  mkdirSync(dir, { recursive: true });
  const db = new DatabaseSync(join(dir, 'abc.db'));
  db.exec('CREATE TABLE steps(idx INTEGER PRIMARY KEY, step_type INTEGER, metadata BLOB)');
  const insert = db.prepare('INSERT INTO steps(step_type, metadata) VALUES (?, ?)');
  insert.run(14, Buffer.from([10, 2, 8, 1]));
  insert.run(15, Buffer.from([10, 2, 8, 2, 66, 2, 8, 45]));
  insert.run(14, Buffer.from([10, 2, 8, 51]));
  insert.run(17, Buffer.from([10, 2, 8, 81]));
  db.close();
  for (const restore of [agyHistory, mobileHistory]) {
    const events = await restore(replay, 'abc', home);
    assert.deepEqual(events.filter(e => e.type === 'turn.end').map(e => e.time), [45000, 81000]);
    assert.deepEqual(events.filter(e => e.type === 'user.message').map(e => e.time), [1000, 51000]);
    assert.deepEqual(events.filter(e => e.images).map(e => e.imageTime), [1000, 51000]);
    const log = new Transcript();
    log.apply({ events });
    assert.equal(log.metrics.elapsed, 74000);
    assert.match(log.rows.at(-1).text, /^Worked for 30s • /);
    const incomplete = await restore(replay.slice(4), 'abc', home);
    assert.equal(incomplete.at(-1).time, undefined);
    assert.equal(incomplete.find(e => e.images).imageTime, undefined);
    const missing = new Transcript();
    missing.apply({ events: await restore(replay, 'def', home) });
    assert.equal(missing.rows.at(-1).text, 'Completed');
  }
});

test('Antigravity matches merged ACP inputs against consecutive user steps before restoring durations', async t => {
  const home = mkdtempSync(join(tmpdir(), 'agy-merged-'));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const dir = join(home, '.gemini', 'antigravity-cli', 'conversations');
  mkdirSync(dir, { recursive: true });
  const db = new DatabaseSync(join(dir, 'abc.db'));
  db.exec('CREATE TABLE steps(idx INTEGER PRIMARY KEY, step_type INTEGER, metadata BLOB, step_payload BLOB)');
  const insert = db.prepare('INSERT INTO steps(step_type, metadata, step_payload) VALUES (?, ?, ?)');
  function user(time, text) {
    const bytes = Buffer.from(text);
    insert.run(14, Buffer.from([10, 2, 8, time]), Buffer.from([154, 1, bytes.length + 2, 18, bytes.length, ...bytes]));
  }
  user(1, '你');
  insert.run(101, Buffer.from([10, 2, 8, 2]), null);
  user(3, '好');
  insert.run(15, Buffer.from([66, 2, 8, 45]), null);
  user(51, 'he');
  user(53, 'llo');
  insert.run(15, Buffer.from([66, 2, 8, 81]), null);
  db.close();
  const merged = replay.map(e => e.type === 'user.message' && e.turn === 1 ? { ...e, text: '你好' } : e);
  for (const restore of [agyHistory, mobileHistory]) {
    const events = await restore(merged, 'abc', home);
    assert.deepEqual(events.filter(e => e.type === 'turn.start').map(e => e.time), [1000, 51000]);
    assert.deepEqual(events.filter(e => e.images).map(e => e.imageTime), [1000, 51000]);
    assert.deepEqual(events.filter(e => e.type === 'turn.end').map(e => e.time), [45000, 81000]);
    const log = new Transcript();
    log.apply({ events });
    assert.match(log.rows.at(-1).text, /^Worked for 30s • /);
    assert.equal((await restore(replay, 'abc', home)).at(-1).time, undefined);
    assert.equal((await restore(merged.slice(0, 4), 'abc', home)).at(-1).time, undefined);
  }
});
