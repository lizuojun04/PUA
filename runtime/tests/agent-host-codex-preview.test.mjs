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

test('Codex resume with a native API restores goals from CODEX_HOME across history pages', async t => {
  const { HarnessRegistry } = await import('../agent-host/lib/agents/harness-registry.js');
  const home = await mkdtemp(join(tmpdir(), 'pua-goals-'));
  const previous = process.env.CODEX_HOME;
  process.env.CODEX_HOME = home;
  t.after(() => {
    if (previous === undefined) delete process.env.CODEX_HOME;
    else process.env.CODEX_HOME = previous;
  });
  t.after(() => rm(home, { recursive: true, force: true }));
  const id = 'c8e85a8a-74e8-477a-ae5a-42b40ced7015';
  await mkdir(join(home, 'sessions'));
  const entry = (time, payload, type = 'event_msg') => JSON.stringify({ timestamp: new Date(time * 1000).toISOString(), type, payload }) + '\n';
  const goal = { threadId: id, objective: 'First objective\nsecond line', status: 'active', createdAt: 10, updatedAt: 10 };
  const record = { type: 'thread_goal_updated', threadId: id, goal };
  await writeFile(join(home, 'sessions', 'rollout-2026-12-18-' + id + '.jsonl'),
    entry(1, { id, history_mode: 'paginated' }, 'session_meta') +
    entry(4, { type: 'item_completed', thread_id: id, item: { type: 'UserMessage', id: 'first', content: [{ type: 'text', text: 'Earlier' }] } }) +
    entry(10, { type: 'message', role: 'user', content: 'internal context' }, 'response_item') +
    entry(10, record) + entry(11, { ...record, threadId: 'other' }) +
    entry(12, { type: 'item_completed', thread_id: id, item: { type: 'AgentMessage', id: 'reply', content: [{ type: 'Text', text: 'Working' }] } }) +
    entry(13, { ...record, goal: { ...goal, updatedAt: 13, objective: 'Later update' } }) +
    entry(20, { type: 'task_started' }));
  const preview = await largeCodexPreview(id, 3, home);
  assert.deepEqual(preview.events.map(e => e.type), ['goal.message', 'assistant.message', 'goal.message']);
  assert.equal(preview.events[2].goal.objective, 'Later update');
  assert.equal(preview.events[0].goal.objective, goal.objective);
  assert.equal((await largeCodexPreview(id, 2, home, preview.next)).events[0].text, 'Earlier');
  const start = time => ({ type: 'turn.start', origin: 'system', time: time * 1000 });
  const native = { call: () => assert.fail('Goal replay should read the local rollout') };
  const replay = await new HarnessRegistry([]).history('codex', id, [start(20)], native);
  assert.deepEqual(replay.events, [start(20)]);
  const [snapshot] = replay.append([{ type: 'goal.change', operation: 'update', goal: { id: preview.events[0].goal.id } }]);
  assert.equal(snapshot.historical, true);
  const page = await replay.older([start(4), start(10), start(13)]);
  assert.deepEqual(page, [start(4), preview.events[0], start(10), preview.events[2], start(13)]);
  assert.deepEqual(await replay.older([start(1)]), [start(1)]);
});

test('a goal cleared on a newer page stays cleared when older turns are fetched', async t => {
  const { codexHistory } = await import('../agent-host/lib/agents/codex-preview.js');
  const home = await mkdtemp(join(tmpdir(), 'pua-closed-goal-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const id = 'c8e85a8a-74e8-477a-ae5a-42b40ced7015';
  await mkdir(join(home, 'sessions'));
  const line = (time, payload, type = 'event_msg') => JSON.stringify({ type, timestamp: new Date(time * 1000), payload }) + '\n';
  const update = updatedAt => line(updatedAt, { type: 'thread_goal_updated', threadId: id,
    goal: { objective: 'Work', createdAt: 4, updatedAt, status: 'active' } });
  await writeFile(join(home, 'sessions', 'rollout-2026-12-18-' + id + '.jsonl'),
    line(1, { id, history_mode: 'paginated' }, 'session_meta') + update(4) + update(5) +
    line(12, { type: 'thread_goal_cleared', threadId: id }));
  const start = time => ({ type: 'turn.start', time: time * 1000 });
  const replay = await codexHistory([start(10)], id, home);
  const page = await replay.older([start(4)]);
  assert.equal(page.length, 2);
  assert.equal(page[0].goal.phase, 'cleared');
  assert.equal(page[0].time, 4000);
});
