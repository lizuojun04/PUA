import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { App } from '../agent-host/lib/tui/app.js';

function open(items, number, fail) {
  const frames = [], writes = [];
  const app = new App(frame => frames.push(frame));
  app.agent = 'peer';
  app.key = 'peer/session';
  const review = { command: 'artifact', instanceId: 'abc', number };
  app.link = { alias: 'lab', call: async msg => {
    assert.equal(msg.key, app.key);
    if (msg.op === 'submit') return { accepted: true, command: true, review };
    assert.equal(msg.op, 'review');
    assert.equal(msg.instanceId, 'abc');
    if (msg.action === 'list') return { items };
    if (msg.action === 'read') return { item: items.find(i => i.id === msg.artifact) };
    writes.push(msg);
    if (fail) throw Error('Review is stale');
    return { accepted: true };
  }};
  const done = app.input({ticket: 1, text: number ? '/artifact ' + number : '/artifact'});
  return { frames, writes, done, menu: () => frames.findLast(f => f.menu)?.menu,
    async input(answer) {
      await app.input({id:app.ui.active.id, ...answer});
      await tick();
    } };
}

const a = { id: 'plan.md', text: '# Plan', revision: 'rev1', canComment:true, canDecide:true };
const b = { id: 'shot.png', image: 'imageBytes', revision: 'rev2', canComment:true, canDecide:true };

test('full-screen artifact list, switch, cancel, then approve with an optional note', async () => {
  const { frames, writes, done, menu, input } = open([a, b]);
  await tick();
  assert.equal(menu().fullscreen, true);
  await input({index: 0});
  assert.equal(menu().view.text, a.text);
  await input({step:'next'});
  assert.deepEqual(menu().view, {kind:'image', text:b.image});
  await input({step:'reject'});
  assert.equal(menu().rows[0].label, 'Cancel');
  await input({index:0});
  assert.equal(writes.length, 0);
  await input({step:'approve'});
  await input({index:1});
  await input({text:' looks good '});
  assert.match(menu().detail, /review service/);
  await input({index:2});
  await done;
  assert.equal(writes.length, 1);
  assert.equal(writes[0].revision, b.revision);
  assert.equal(writes[0].comment, 'looks good');
  assert.equal(writes[0].action, 'approve');
  assert.ok(frames.some(f => f.accepted === 1));
  assert.ok(frames.some(f => f.notice?.includes('Review sent')));
});

test('numbered review opens directly and a comment alone cannot approve', async () => {
  const { menu, writes, input, done } = open([a,b], 1);
  await tick();
  assert.equal(menu().view.text, a.text);
  await input({step:'comment'});
  await input({text:' '});
  assert.ok(menu().input);
  await input({text:'请说明原因'});
  await input({index:2});
  await done;
  assert.equal(writes[0].action, 'comment');
  assert.equal(writes[0].comment, '请说明原因');
});

test('an empty review can refresh and close without rejecting the accepted ticket', async () => {
  const items = [];
  const { menu, frames, writes, input, done } = open(items);
  await tick();
  assert.equal(menu().review, 'empty');
  items.push(a);
  await input({step:'refresh'});
  assert.equal(menu().view.text, a.text);
  await input({cancel:true});
  await done;
  assert.ok(!frames.some(f => f.rejected));
  assert.equal(writes.length, 0);
});

test('a failed rejection is displayed without re-submitting the slash command', async () => {
  const { frames, writes, input, done } = open([a], undefined, true);
  await tick();
  await input({step:'reject'});
  await input({index:2});
  await done;
  assert.equal(writes[0].action, 'reject');
  assert.ok(frames.some(f => f.notice === 'Review is stale'));
  assert.ok(!frames.some(f => f.rejected));
});
