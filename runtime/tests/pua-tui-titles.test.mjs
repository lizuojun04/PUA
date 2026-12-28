import assert from 'node:assert/strict';
import test from 'node:test';
import { App } from '../agent-host/lib/tui/app.js';
import { WindowTitle } from '../agent-host/lib/tui/window-title.js';

function fixture(ssh = false) {
  const sent = [];
  const app = new App(() => {});
  app.windowTitle = new WindowTitle(undefined, msg => sent.push(msg.terminalTitle), ssh);
  app.settings = {};
  app.link = { alias: '', info: { hostname: 'server01' } };
  app.agents = [{ id: 'custom', label: 'Echo' }];
  app.agent = 'custom';
  app.cwd = '/tmp/Project';
  async function title(frame) {
    app.header(frame && app.log.apply(frame));
    await app.windowTitle.pending;
    return sent.at(-1);
  }
  return { app, sent, title };
}

test('terminal titles follow Host state without leaking prompt fallbacks or repeating frames', async () => {
  const { app, sent, title } = fixture();
  assert.equal((await title()).text, ' PUA');
  app.key = 'session1';
  app.log.firstPrompt = 'private';
  assert.equal((await title()).text, ' Echo · Project');
  const active = { status: 'running', title: 'Task\nA\x1b\x07' };
  assert.deepEqual(await title(active), { text: 'Echo · Task A', spin: true });
  await title(active);
  assert.equal(sent.length, 3);
  assert.deepEqual(await title({ activity: { kind: 'compaction' } }), { text: 'Echo · Compacting', spin: true });
  const request = type => ({ type, request: { requestId: type } });
  assert.equal((await title({ events: [request('question.request')] })).text, '? Echo · Task A');
  assert.equal((await title({ events: [request('permission.request')] })).text, ' Echo · Task A');
  assert.equal((await title({ status: 'idle', events: [{ type: 'turn.end', outcome: 'failed' }] })).text, '× Echo · Task A');
  app.link.closed = true;
  assert.equal((await title()).text, '󰖪 Echo · Task A');
  app.settings.titles = false;
  assert.equal(await title(), null);
});

test('SSH uses the remote display name and a connected host takes precedence', async () => {
  const { app, title } = fixture(true);
  assert.equal((await title()).text, ' server01 · PUA');
  app.link.snapshot = { hostName: 'lab' };
  app.key = 'a';
  app.log.title = '双臂实验';
  assert.equal((await title()).text, ' lab · Echo · 双臂实验');
  app.link.alias = 'cluster';
  app.link.snapshot = { hostName: '计算节点' };
  assert.equal((await title()).text, ' 计算节点 · Echo · 双臂实验');
});

test('only live successful turns show a completion mark and refocusing acknowledges it', async () => {
  const { app, title } = fixture();
  app.key = 'a';
  const events = [{ type: 'turn.start' }, { type: 'assistant.message', text: 'Done' }, { type: 'turn.end' }];
  app.log.apply({ events });
  assert.equal((await title()).text, ' Echo · Project');
  await app.input({ action: 'notificationView', view: { focused: false } });
  assert.equal((await title({ events })).text, '✓ Echo · Project');
  assert.equal((await title()).text, '✓ Echo · Project');
  await app.input({ action: 'notificationView', view: { focused: true } });
  assert.equal((await title()).text, ' Echo · Project');
  assert.equal((await title({ events: [{ type: 'turn.start' }, { type: 'turn.end', outcome: 'interrupted' }] })).text, ' Echo · Project');
});
