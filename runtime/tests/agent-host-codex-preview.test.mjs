import assert from 'node:assert/strict';
import { mkdtemp, mkdir, open, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { codexPreview, codexImage } from '../agent-host/lib/agents/codex-preview.js';

const largeCodexPreview = (id, limit, home, before) => codexPreview(id, { limit, home, before }, () => undefined);

test('large Codex previews read visible completed messages, ignore partial appends and never mix threads', async t => {
  const home = await mkdtemp(join(tmpdir(), 'pua-preview-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const id = 'c8e85a8a-74e8-477a-ae5a-42b40ced7015';
  const dir = join(home, 'sessions/2026/12/01');
  await mkdir(dir, { recursive: true });
  const path = join(dir, 'rollout-2026-12-01-' + id + '.jsonl');
  const row = (type, payload) => JSON.stringify({ type, payload }) + '\n';
  const msg = (type, text, thread = id) => row('event_msg', {
    type: 'item_completed', thread_id: thread, completed_at_ms: 1000,
    item: { id: text, type, phase: text === 'one' ? 'commentary' : undefined, content: [{ type: type === 'UserMessage' ? 'text' : 'Text', text }] },
  });
  await writeFile(path, row('session_meta', { id, history_mode: 'paginated' }));
  assert.equal(await largeCodexPreview(id, 10, home), undefined);
  const file = await open(path, 'r+');
  try {
    await file.write('\n' + msg('UserMessage', 'first') + msg('AgentMessage', 'one'), 12 * 1024 * 1024);
    await file.write('\n' + msg('UserMessage', 'second') + msg('AgentMessage', 'two'), 33 * 1024 * 1024);
    await file.write('\n' + msg('UserMessage', 'hi') + msg('Reasoning', 'hidden')
      + msg('AgentMessage', 'different', 'other'), 70 * 1024 * 1024);
    await file.write('\n' + msg('AgentMessage', 'answer')
      + '{"type":"event_msg"', 88 * 1024 * 1024);
  } finally { await file.close(); }
  const { events, hasEarlier } = await largeCodexPreview(id, 10, home);
  assert.equal(hasEarlier, true);
  assert.deepEqual(events.map(e => e.id), ['first', 'one', 'second', 'two', 'hi', 'answer']);
  assert.equal(events[1].phase, 'commentary');
  assert.equal(events.at(-1).blocks[0].text, 'answer');
  const tail = await largeCodexPreview(id, 2, home);
  const middle = await largeCodexPreview(id, 2, home, tail.next);
  const first = await largeCodexPreview(id, 2, home, middle.next);
  assert.equal(first.next, undefined);
  assert.deepEqual([...first.events, ...middle.events, ...tail.events], events);
});

test('Codex paginated history resolves image-only prompts by item and content index, never by a client file path', async t => {
  const home = await mkdtemp(join(tmpdir(), 'pua-pictures-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const id = 'c8e85a8a-74e8-477a-ae5a-42b40ced7015';
  await mkdir(join(home, 'sessions'));
  const file = join(home, 'sessions', 'rollout-date-' + id + '.jsonl');
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  const content = [{ type: 'image', image_url: 'data:image/png;base64,' + png }, { type: 'local_image', path: 'gone.png' }];
  const completed = item => ({type:'event_msg', payload:{ type:'item_completed', thread_id:id, turn_id:'turn', item }});
  const lines = [
    {type:'session_meta', payload:{id, cwd:home, history_mode:'paginated'}},
    { ...completed({ type:'UserMessage', id:'item', client_id:'client', content }), timestamp:'2026-05-08T01:00:00Z' },
    completed({ type:'AgentMessage', id:'final', content:[{ type:'Text', text:'done' }] }),
  ];
  await writeFile(file, lines.map(e => JSON.stringify(e)).join('\n') + '\n');
  const tail = await codexPreview(id, {home, limit:1}, () => assert.fail('tail should not start a catalog scan'));
  assert.equal(tail.events[0].anchor, 'final');
  assert.ok(tail.next);
  const {events} = await codexPreview(id, {home}, () => undefined);
  assert.equal(events[0].id, 'client');
  assert.equal(events[0].imageTime, Date.parse(lines[1].timestamp));
  const preview = await codexPreview(id, {home}, () => ({
    events: [{ type: 'user.message', anchor: 'item', time: 123, imageTime: 456 }],
  }));
  assert.equal(preview.events[0].imageTime, events[0].imageTime);
  assert.deepEqual(events[0].images, [{id:'item#0'}, {id:'item#1'}]);
  assert.equal(events[1].attemptId, 'codex-turn:turn');
  assert.ok(!JSON.stringify(events).includes(png));
  assert.equal((await (await codexImage(id, 'item#0', home)).read()).toString('base64'), png);
  await assert.rejects(codexImage(id, 'item#1', home), {code:'ENOENT'});
  assert.equal(await codexImage(id, file, home), undefined);
});

test('a dormant Codex branch reads parent pictures only before the native fork boundary', async t => {
  const home = await mkdtemp(join(tmpdir(), 'pua-parent-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const parent = 'c8e85a8a-74e8-477a-ae5a-42b40ced7015';
  const branch = 'c8e85a8a-74e8-477a-ae5a-42b40ced7016';
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  await mkdir(join(home,'sessions'));
  const file = id => join(home,'sessions','rollout-date-'+id+'.jsonl');
  const header = (id,history_base) => JSON.stringify({type:'session_meta',payload:{id, history_mode:'paginated',history_base}})+'\n';
  const line = (thread_id,ordinal,id) => JSON.stringify({ordinal,type:'event_msg',payload:{type:'item_completed',thread_id,
    item:{type:'UserMessage',id,content:[{type:'text',text:id},{type:'image',image_url:'data:image/png;base64,'+png}]}}})+'\n';
  const start = header(parent) + line(parent,1,'前');
  await writeFile(file(parent), start + line(parent,2,'excluded'));
  const base = {thread_id:parent,end_byte_offset:Buffer.byteLength(start),end_ordinal_exclusive:2};
  await writeFile(file(branch), header(branch,base) + line(branch,3,'new'));
  const tail = await largeCodexPreview(branch,1,home);
  const earlier = await largeCodexPreview(branch,1,home,tail.next);
  assert.deepEqual([...earlier.events,...tail.events].map(e=>e.text),['前','new']);
  assert.equal((await (await codexImage(branch,'前#1',home)).read()).toString('base64'),png);
  assert.equal(await codexImage(branch,'excluded#1',home),undefined);
});
