import assert from 'node:assert/strict';
import test from 'node:test';
import { fixture, gate, load, signal } from './fixtures/session-first-write-runtime.mjs';

const { createUserMessage } = await load('dsh-llm');
const message = text => createUserMessage({ content: [{ type: 'text', text }], source: { kind: 'user' } });

async function storedEvents(f) {
  const handle = await f.ctx.sessionPersistence.open(f.id, 'read');
  try {
    const { events } = await handle.read();
    assert.deepEqual(events.map(event => event.seq), events.map((_, index) => index));
    return events;
  } finally { await handle.close(); }
}

test('management returns while its asynchronous notice is still waiting for first persistence', { timeout: 20000 }, async t => {
  const f = await fixture(t), entered = gate(), release = gate();
  const persistence = f.ctx.sessionPersistence, original = persistence.materialize;
  let paused = false, noticeSettled = false;
  t.signal.addEventListener('abort', () => release.release(), { once: true });
  t.mock.method(persistence, 'materialize', async function (header, ...args) {
    if (header.id === f.id && !paused) { paused = true; entered.release(); await release.promise; }
    return original.call(this, header, ...args);
  });
  try {
    const task = await f.schedule.remoteCreate(f.request(), signal());
    f.schedule.notifications.then(() => { noticeSettled = true; });
    await entered.promise;
    assert.equal(noticeSettled, false);
    assert.equal((await f.stored()).some(value => value.record.id === task.id), true);
    release.release();
    await f.schedule.notifications;
    assert.ok((await storedEvents(f)).length > 0);
    assert.equal((await f.schedule.history({ id: task.id, limit: 10 })).records.length, 0);
  } finally { release.release(); }
});

test('concurrent cold service and session flushes materialize one empty artifact', async t => {
  const f = await fixture(t), persistence = f.ctx.sessionPersistence;
  const original = persistence.materialize;
  let materializations = 0;
  t.mock.method(persistence, 'materialize', async function (header, ...args) {
    if (header.id === f.id) materializations++;
    return original.call(this, header, ...args);
  });
  await Promise.all([persistence.flush(), f.ctx.sessions.flush(f.agent.session), persistence.flush()]);
  assert.equal(materializations, 1);
  assert.deepEqual(await storedEvents(f), []);
});

test('closing an untouched created Agent still leaves no durable artifact', async t => {
  const f = await fixture(t), persistence = f.ctx.sessionPersistence;
  await f.owner.dispose();
  assert.equal(await persistence.stat(f.id), undefined);
  assert.equal(persistence.tracker.writers.has(f.id), false);
});
