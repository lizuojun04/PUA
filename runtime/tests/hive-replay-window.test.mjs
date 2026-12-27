import assert from 'node:assert/strict';
import test from 'node:test';
import { Feed } from '../agent-host/lib/hive/feed.js';

test('trim drops expired attempt indexes while keeping later chunks replaceable', () => {
  const feed = new Feed({ maxEntries: 3 });
  for (let i = 0; i < 1000; i++) feed.append('delta', { k: i });
  assert.equal(feed.keys.size, 3);
  feed.append('a', { k: 'live' });
  feed.append('b', { k: 'live' });
  feed.trim(1001);
  assert.deepEqual([...feed.keys.get('live')], [1002]);
  feed.append('final', { x: 'live' });
  assert.deepEqual(feed.after(0), [[1003, 'final', { x: 'live' }]]);
  assert.equal(feed.keys.size, 0);
});

test('sparse replay resolves the preceding retained mark, including unmarked entries', () => {
  const feed = new Feed();
  feed.accept([[1, 0, { b: 'first' }], [20, 0, { b: 'second' }], [100, 0], [500000, 0, { b: 'last' }]]);
  feed.trim(1);
  assert.equal(feed.markAt(19), 'first');
  assert.equal(feed.markAt(99), 'second');
  assert.equal(feed.markAt(499999), undefined);
  assert.equal(feed.markAt(500001), 'last');
  assert.equal(feed.agrees({epoch: feed.epoch, after: 90, mark: 'second'}), true);
});

test('eviction handles replaced entries at the floor and preserves resume marks', () => {
  const feed = new Feed({ maxEntries: 2 });
  feed.append('start', { k: 't', b: 'first' });
  feed.append('middle', { b: 'second' });
  feed.append('done', { x: 't', b: 'third' });
  feed.append('last');
  assert.equal(feed.floor, 2);
  assert.equal(feed.floorMark, 'second');
  assert.deepEqual(feed.after(2).map(e => e[0]), [3, 4]);
  feed.accept([[10, 'sparse'], [20, 'sparse'], [30, 'sparse']]);
  assert.equal(feed.floor, 10);
  assert.equal(feed.floorMark, 'third');
  assert.deepEqual(feed.after(0).map(e => e[0]), [20, 30]);
});

test('relay acknowledgements drop single and multi-part keys across sparse and dense prefixes', () => {
  const feed = new Feed();
  feed.accept([[1, 'start', { k: 'start', b: 'a' }], [3, 'part', { k: 'chunk' }], [4, 'part', { k: 'chunk' }],
    [5, 'next', { k: 'tail', b: 'b' }], [6, 'next'], [7, 'next']]);
  feed.trim(1);
  assert.equal(feed.keys.has('start'), false);
  feed.trim(3);
  assert.deepEqual(feed.after(0).map(e => e[0]), [4, 5, 6, 7]);
  feed.append('done', { x: 'chunk' });
  feed.append('end', { x: 'tail' });
  assert.equal(feed.keys.size, 0);
  assert.deepEqual(feed.after(0).map(e => e[0]), [6, 7, 8, 9]);
  feed.trim(9);
  assert.equal(feed.entries.size, 0);
});
