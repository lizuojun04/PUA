import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { fixture, load, events, userRequests, inserted } from './fixtures/input-receipts-runtime.mjs';

const sharp = createRequire(join(resolve(process.env.DSH_PREFIX), 'package.json'))('sharp');
const png = (await sharp({ create: { width: 2, height: 2, channels: 3, background: { r: 100, g: 120, b: 140 } } }).png().toBuffer()).toString('base64');
const deferred = () => Promise.withResolvers();

async function imageFixture(t, { failFirst = false } = {}) {
  const held = deferred(), entered = deferred(), started = deferred(), storage = deferred();
  t.after(() => { held.resolve(); storage.resolve(); });
  const f = await fixture(t), live = await f.open();
  const { ctx, agent, controller, apiAgents } = live;
  const maintenance = agent.runMaintenance(async () => { entered.resolve(); await held.promise; });
  await entered.promise;
  const counts = { admissions: 0, bindings: 0 };
  const save = ctx.attachments.saveImages.bind(ctx.attachments);
  ctx.attachments.saveImages = async inputs => {
    counts.admissions++;
    assert.equal(inputs[0].mediaType, 'image/png');
    assert.equal(Buffer.from(inputs[0].data).subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
    if (counts.admissions === 1) {
      started.resolve(); await storage.promise;
      if (failFirst) throw Error('controlled image storage failure');
    }
    return save(inputs);
  };
  const bind = ctx.fileUploads.bindPrompt.bind(ctx.fileUploads);
  ctx.fileUploads.bindPrompt = (...args) => { counts.bindings++; return bind(...args); };
  const submit = (requestId, mode = 'followup') => controller.prompt({
    sessionId: f.id, requestId, mode,
    content: [{ type: 'image', mediaType: 'image/png', data: png }],
  }, { kind: 'user', rpcId: requestId });
  async function overlap(secondId = 'same-id', mode = 'followup') {
    const first = submit('same-id', mode).then(value => ({ value }), error => ({ error }));
    await started.promise;
    const firstTail = apiAgents.imageAdmissionChains.get(agent);
    const second = submit(secondId, mode);
    for (let i = 0; i < 12; i++) await Promise.resolve();
    assert.notEqual(apiAgents.imageAdmissionChains.get(agent), firstTail, 'retry joined the actual image admission queue');
    assert.equal(counts.admissions, 1);
    assert.equal(agent.inbox.nextTurn.length + agent.inbox.nextStep.length, 0);
    storage.resolve();
    return { first: await first, second: await second };
  }
  async function complete() {
    held.resolve(); await maintenance; await agent.whenIdle();
    return userRequests(agent);
  }
  return { ...live, id: f.id, counts, submit, overlap, complete };
}

for (const mode of ['followup', 'steer']) test(`overlapping ${mode} image retries commit one business input`, { timeout: 5000 }, async t => {
  const f = await imageFixture(t);
  assert.deepEqual(await f.overlap('same-id', mode), { first: { value: { accepted: true } }, second: { accepted: true } });
  assert.equal(f.agent.inbox.nextTurn.length + f.agent.inbox.nextStep.length, 1);
  assert.equal(f.counts.bindings, 1);
  assert.equal(f.counts.admissions, 1, '0.3 checks the durable receipt before a serialized retry repeats storage');
  assert.equal(inserted(f.agent, 'same-id').length, 1);
  assert.equal((await f.complete()).length, 1);
  assert.deepEqual(await f.submit('same-id', mode), { accepted: true });
  assert.equal(f.counts.admissions, 1);
});

test('different request IDs remain distinct after overlapping admission', { timeout: 5000 }, async t => {
  const f = await imageFixture(t);
  assert.deepEqual(await f.overlap('different-id'), { first: { value: { accepted: true } }, second: { accepted: true } });
  assert.equal(f.counts.bindings, 2);
  assert.equal(f.counts.admissions, 2);
  assert.equal(f.agent.inbox.nextTurn.length, 2);
  assert.deepEqual((await f.complete()).map(message => message.requestId), ['same-id', 'different-id']);
});

test('failed first storage admission does not suppress a queued same-ID retry', { timeout: 5000 }, async t => {
  const f = await imageFixture(t, { failFirst: true });
  const result = await f.overlap();
  assert(result.first.error);
  assert.deepEqual(result.second, { accepted: true });
  assert.equal(f.counts.bindings, 1);
  assert.equal(f.counts.admissions, 2);
  assert.equal(f.agent.inbox.nextTurn.length, 1);
  assert.equal((await f.complete()).length, 1);
});
