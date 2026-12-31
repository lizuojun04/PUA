import { test } from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as tick } from 'node:timers/promises';
import { App } from '../agent-host/lib/tui/app.js';
import { pendingRequests } from '../agent-host/lib/tui/requests.js';

const question = (requestId, ...questions) => ({ type: 'question.request', request: { requestId, questions } });
const permission = { type: 'permission.request', request: {
  requestId: 'p', toolName: 'shell', input: { command: 'private command' },
  options: [{ kind: 'reject', label: 'Reject', id: 'no' }, { kind: 'allow-once', label: 'Allow', id: 'yes' }],
} };

async function client() {
  const frames = [], sent = [];
  const app = new App(frame => frames.push(frame));
  let receive;
  app.link = { alias: '', call: async (message, callback) => {
    if (message.op !== 'watch') return void sent.push(message);
    receive = callback;
    receive({ key: 'demo/chat', sessionId: 'chat', backendId: 'demo', status: 'idle', capabilities: {}, events: [] });
    return new Promise(() => {});
  }};
  await app.attach({ key: 'demo/chat' });
  const rows = () => frames.findLast(frame => frame.head).head.requests;
  const reply = async result => {
    await app.input({ id: app.ui.active.id, ...result });
    await tick();
  };
  return { app, sent, rows, receive, reply, menu: () => frames.findLast(f => f.menu).menu,
    open: requestId => app.input({ action: 'answer', draft: app.id, requestId }) };
}

test('pending titles use native labels, never approval inputs or user answers', async () => {
  const { app, receive, rows, reply } = await client();
  receive({ events: [
    question('a', { header: ' Header ', question: 'Body', detail: 'More' }),
    question('b', { header: '  ', question: 'Body', detail: 'More' }),
    question('c', { detail: 'More' }), question('d', {}),
    permission, { type: 'permission.request', request: { requestId: 'p2', title: 'Access', toolName: 'x' } },
    { type: 'permission.request', request: { requestId: 'p3' } },
    { type: 'ask.request', id: 'f', question: 'Free text' },
  ] });
  assert.deepEqual(rows().map(r => r.title), ['Header', 'Body', 'More', 'Question 4', 'shell', 'Access', 'Permission request', 'Free text']);
  assert.deepEqual(rows().filter(r => r.approval).map(r => r.id), ['p', 'p2', 'p3']);
  assert.ok(!JSON.stringify(rows()).includes('private command'));
  await reply({ cancel: true });
  assert.equal(app.ui.active, undefined);
  assert.equal(rows().length, 8);
  receive({ op: 'closed' });
  assert.deepEqual(rows(), []);
});

test('the F3 choice targets its original request, not the queue position or a different session', async () => {
  const { app, receive, reply, rows, sent, open, menu } = await client();
  receive({ events: [question('q', { question: 'One?' }), permission] });
  await reply({ cancel: true });
  await app.input({ action: 'answer', draft: 'previous', requestId: 'p' });
  assert.equal(app.ui.active, undefined);
  const approval = open('p');
  assert.equal(menu().title, 'shell');
  await reply({ index: 1 });
  await approval;
  assert.equal(app.ui.active, undefined);
  assert.deepEqual(rows().map(r => r.id), ['q']);
  assert.deepEqual(sent, [{ op: 'permission', key: 'demo/chat', requestId: 'p', decision: { kind: 'allow-once', optionId: 'yes' } }]);
  await open('p');
  assert.equal(app.ui.active, undefined);
  const answer = app.input({ text: '/pua:answer' });
  await reply({ index: 0 });
  assert.equal(menu().input, true);
  receive({ events: [{ type: 'question.settled', requestId: 'q' }] });
  await answer;
  assert.equal(app.ui.active, undefined);
  assert.deepEqual(rows(), []);
  assert.equal(sent.length, 1);
});

test('Esc keeps partial answers, selections and free text in the pending request only', async () => {
  const { app, receive, reply, rows, sent, open, menu } = await client();
  receive({ events: [question('q',
    { id: 'a', header: 'First', options: [{label: 'Yes'}] },
    { id: 'b', question: 'Second', multiSelect: true, options: [{label: 'A'}, {label: 'B'}] })] });
  await reply({ index: 0 });
  await reply({ index: 1 });
  await reply({ index: 3 });
  assert.equal(menu().keepDraft, true);
  await reply({ cancel: true, draft: 'unfinished' });
  await reply({ cancel: true });
  assert.deepEqual(rows(), [{ id: 'q', title: 'Second' }]);
  assert.equal(sent.length, 0);
  const answer = open('q');
  assert.match(menu().detail, /Question 2 of 2/);
  assert.equal(menu().rows[2].label, '✓ B');
  await reply({ index: 3 });
  assert.equal(menu().value, 'unfinished');
  await reply({ text: 'finished' });
  await answer;
  assert.deepEqual(sent[0].answers.answers, [
    { id: 'a', selected: ['Yes'], custom: undefined }, { id: 'b', selected: ['B'], custom: 'finished' },
  ]);
  assert.deepEqual(rows(), []);
  assert.equal(pendingRequests(app.log).length, 0);
});

test('secret answers are not retained and a settled custom input cannot reopen', async () => {
  const { app, receive, reply, rows, sent, open, menu } = await client();
  receive({ events: [question('q', { id: 'key', question: 'Key', secret: true })] });
  await reply({ index: 0 });
  assert.equal(menu().keepDraft, undefined);
  await reply({ cancel: true, draft: 'not retained' });
  await reply({ cancel: true });
  const result = open('q');
  await reply({ index: 0 });
  assert.equal(menu().value, '');
  receive({ events: [{ type: 'turn.end' }] });
  await result;
  assert.deepEqual(rows(), []);
  assert.equal(sent.length, 0);
  assert.equal(app.ui.active, undefined);
});
