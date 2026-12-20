import assert from 'node:assert/strict';
import { mkdtemp, mkdir, open, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { largeCodexPreview } from '../agent-host/lib/agents/codex-preview.js';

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
