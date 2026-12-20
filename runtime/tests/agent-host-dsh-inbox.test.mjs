// Exercise the local DSH profile hook over an actual session socket.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { apply, dshReplay, steerDsh } from '../agent-host/lib/agents/dsh-steer.js';

test('DSH text goes to the selected running inbox, and a resumed CLI continues the native event timeline', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'pua-'));
  const ctx = new EventEmitter();
  apply(ctx, { dir });
  t.after(async () => {
    ctx.emit('dispose');
    await rm(dir, { recursive: true, force: true });
  });
  const sent = [];
  const events = [
    { type: 'turn/start', seq: 3, data: { turn: 1 } },
    { type: 'user/message', seq: 4, data: { source: { kind:'user' }, content: [{ type: 'text', text: 'first' }] } },
    { type: 'assistant/message', seq: 7, data: { turn: 1, message: { content: [{ type: 'text', text: 'reply' }] } } },
    { type: 'turn/end', seq: 8, data: { turn: 1, reason: { kind:'completed' } } },
  ];
  for (const id of ['a','b']) {
    ctx.emit('agent/created', { agent: {
      status: id === 'a' ? 'running' : 'idle',
      session: { id, snapshotEvents: () => events },
      steer: message => sent.push([id, message.content[0].text]),
    } });
  }
  assert.equal(await steerDsh(dir, 'a', '追加\n?'), 'ok');
  assert.equal(await steerDsh(dir, 'b', 'other'), 'idle');
  assert.deepEqual(sent, [['a','追加\n?']]);
  const replay = await dshReplay(dir, 'a');
  assert.equal(replay.events[1].text, 'first');
  assert.equal(replay.events[2].blocks[0].text, 'reply');
  assert.deepEqual(replay.append([{ type:'user.message', turn:1, seq:1 }]), [{ type:'user.message', turn:2, seq:9 }]);
  events.push({ type:'turn/start', seq:9, data:{ turn:2 } });
  assert.equal((await dshReplay(dir, 'a')).events.at(-1).reason.kind, 'interrupted');
});
