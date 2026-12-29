import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { createAgentCommands, runAgentCommand } from '../agent-host/lib/agents/commands.js';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

const tick = () => new Promise(resolve => setImmediate(resolve));


function fakeModule(told) {
  const sessions = [];
  const backend = (id, label) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set(), sessionId = `s${sessions.length + 1}`;
      const emit = batch => { for (const listener of listeners) listener(batch); };
      const session = {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle', emit,
        capabilities: {
          native: {},
          permissions: { respond(requestId, decision) { told.push(['permission', requestId, decision]); session.status = 'running'; emit([{ type: 'permission.settled', requestId, outcome: 'allowed' }]); } },
          questions: { respond(requestId, answers) { told.push(['question', requestId, answers]); session.status = 'running'; emit([{ type: 'question.settled', requestId }]); }, cancel() {} },
        },
        history: async () => [], subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => { session.status = 'disposed'; emit([{ type: 'session.status', status: 'disposed' }]); },
      };
      sessions.push(session);
      return session;
    },
  });
  return { sessions, module: { claudeBackend: backend('claude', 'Claude Code'), codexBackend: backend('codex', 'Codex'), ACP_PRESETS: [], createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label), useClaudeSdkModule() {}, closeAllCodexHubs() {} } };
}

async function host(t) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'hive-asks-')), told = [], fake = fakeModule(told);
  const hub = new AgentHub({ dataRoot, load: async () => fake.module, peers: [] });
  t.after(async () => { await hub.dispose().catch(() => {}); rmSync(dataRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); });
  const open = async backendId => {
    const key = await hub.start({ backendId, target: { kind: 'create', cwd: '/work' } });
    return { key, session: fake.sessions.at(-1) };
  };
  const asks = async key => hub.pendingAsks(key);
  return { hub, told, open, asks, commands: createAgentCommands(hub) };
}

const bash = { requestId: 'p1', toolName: 'Bash', callId: 'c1', title: 'Claude wants to run a command', command: 'npm test', input: { command: 'npm test' }, options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'allow-always', kind: 'allow-always', label: 'Always allow npm' }, { id: 'reject', kind: 'reject' }] };

test('a permission shows what it wants to do and the options the agent gives; the first answer counts', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  assert.deepEqual(await f.asks(key), []);
  session.status = 'requires-action';
  session.emit([{ type: 'permission.request', request: bash }]);
  assert.deepEqual(await f.asks(key), [{
    id: 'p1', kind: 'permission', title: 'Claude wants to run a command', text: 'npm test', free: false,
    options: [{ id: 'allow-once', label: 'Allow', kind: 'allow-once' }, { id: 'allow-always', label: 'Always allow npm', kind: 'allow-always' }, { id: 'reject', label: 'Reject', kind: 'reject' }],
  }]);
  assert.equal((await f.hub.hive.snapshot()).devices[0].sessions[0].waiting, true);

  const [first, second] = await Promise.all([f.hub.answerAsk(key, 'p1', { option: 'allow-always' }), f.hub.answerAsk(key, 'p1', { option: 'reject' })]);
  assert.deepEqual([first, second], [{}, { already: true }]);
  assert.deepEqual(f.told, [['permission', 'p1', { kind: 'allow-always', optionId: 'allow-always' }]]);
  assert.deepEqual(await f.asks(key), []);
  assert.deepEqual(await f.hub.answerAsk(key, 'p1', { option: 'allow-once' }), { already: true });
});

test('allowing once, refusing with a word, and an option the agent did not give', async t => {
  const f = await host(t), { key, session } = await f.open('codex');
  const request = id => ({ ...bash, requestId: id, options: [{ id: 'accept', kind: 'allow-once', label: 'Yes' }, { id: 'no', kind: 'reject', label: 'No' }] });
  session.emit([{ type: 'permission.request', request: request('p1') }, { type: 'permission.request', request: request('p2') }]);
  assert.deepEqual((await f.asks(key)).map(({ id }) => id), ['p1', 'p2']);
  await assert.rejects(f.hub.answerAsk(key, 'p1', { text: 'sure' }), /option is not one/);
  await assert.rejects(f.hub.answerAsk(key, 'p1', { option: 'yolo' }), /option is not one/);
  assert.equal((await runAgentCommand(f.commands, { op: 'ask-answer', key, ask: 'p1', option: 'yolo' })).error.code, 'bad-request');
  assert.equal((await runAgentCommand(f.commands, { op: 'ask-answer', key })).error.code, 'bad-request');
  await f.hub.answerAsk(key, 'p1', { option: 'accept' });
  await f.hub.answerAsk(key, 'p2', { option: 'no', text: 'use the other folder' });
  assert.deepEqual(f.told, [['permission', 'p1', { kind: 'allow-once', optionId: 'accept' }], ['permission', 'p2', { kind: 'reject', optionId: 'no', message: 'use the other folder' }]]);
});

test('a question with parts is asked one part at a time, and may take the person\'s own words', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  session.emit([{ type: 'question.request', request: { requestId: 'q1', questions: [
    { header: 'Branch', question: 'Which branch do I build on?', options: [{ label: 'main' }, { label: 'dev', description: 'the busy one' }] },
    { question: 'And what should the commit say, in as many words as you like?', options: [{ label: 'fix' }], hideCustomInput: true },
    { question: 'Anything else I should know before I start?', options: [] },
  ] } }]);
  const seen = async () => (await f.asks(key)).map(({ id, kind, title, text, options, free }) => ({ id, kind, title, text, options: options.map(({ id, label, kind }) => `${id}:${label}:${kind}`), free }));
  assert.deepEqual(await seen(), [{ id: 'q1#0', kind: 'question', title: 'Branch', text: 'Which branch do I build on?', options: ['0:main:choice', '1:dev:choice'], free: true }]);

  assert.deepEqual(await f.hub.answerAsk(key, 'q1#0', { option: '1' }), {});
  assert.deepEqual(await f.hub.answerAsk(key, 'q1#0', { option: '0' }), { already: true }, 'a part answered is not asked again');
  const next = await seen();
  assert.deepEqual([next[0].id, next[0].title, next[0].free], ['q1#1', 'And what should the commit say, in as many words as you lik…', false]);
  await assert.rejects(f.hub.answerAsk(key, 'q1#1', { text: 'my words' }), /takes no words/);
  assert.deepEqual(f.told, [], 'the agent hears nothing until the last part');
  await f.hub.answerAsk(key, 'q1#1', { option: '0' });
  assert.deepEqual((await f.asks(key)).map(({ id, free, options }) => [id, free, options.length]), [['q1#2', true, 0]]);
  await assert.rejects(f.hub.answerAsk(key, 'q1#2', {}), /option or text/);
  await f.hub.answerAsk(key, 'q1#2', { text: 'mind the lockfile' });
  assert.deepEqual(f.told, [['question', 'q1', { answers: [{ selected: ['dev'] }, { selected: ['fix'] }, { selected: [], custom: 'mind the lockfile' }] }]]);
  assert.deepEqual(await f.asks(key), []);
});

test('a single question keeps the request\'s own id and may be answered in words', async t => {
  const f = await host(t), { key, session } = await f.open('codex');
  session.emit([{ type: 'question.request', request: { requestId: 'q9', questions: [{ question: 'Which one?', options: [{ label: 'a' }, { label: 'b' }] }] } }]);
  assert.deepEqual((await f.asks(key)).map(({ id, title }) => [id, title]), [['q9', 'Which one?']]);
  await f.hub.answerAsk(key, 'q9', { text: 'neither: c' });
  assert.deepEqual(f.told, [['question', 'q9', { answers: [{ selected: [], custom: 'neither: c' }] }]]);
});

test('a sign-in question cannot be answered from the hive, and is not shown as one', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  session.status = 'requires-action';
  session.emit([{ type: 'question.request', request: { requestId: 'q1', questions: [{ question: 'Paste the key', secret: true, options: [] }] } }]);
  const row = (await f.hub.hive.snapshot()).devices[0].sessions[0];
  assert.deepEqual([row.waiting, row.asks], [true, undefined]);
});

test('an ask answered in the agent\'s own conversation is gone from the hive', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  session.emit([{ type: 'permission.request', request: bash }, { type: 'question.request', request: { requestId: 'q1', questions: [{ question: 'Sure?', options: [{ label: 'yes' }] }] } }]);
  assert.equal((await f.asks(key)).length, 2);
  f.hub.respondPermission(key, 'p1', { kind: 'allow-once' });
  assert.deepEqual((await f.asks(key)).map(({ id }) => id), ['q1']);
  f.hub.answerQuestion(key, 'q1', { answers: [{ selected: ['yes'] }] });
  assert.deepEqual(await f.asks(key), []);
  assert.deepEqual(await f.hub.answerAsk(key, 'q1', { option: '0' }), { already: true });
  assert.equal(f.told.length, 2, 'and the agent was told once each');
});

test('the end of the turn, a stopped session and a session that is gone take their asks with them', async t => {
  const f = await host(t), a = await f.open('claude'), b = await f.open('codex');
  for (const { session } of [a, b]) session.emit([{ type: 'permission.request', request: bash }]);
  a.session.emit([{ type: 'turn.end', turn: 1, reason: { kind: 'aborted' } }]);
  assert.deepEqual(await f.asks(a.key), []);
  assert.deepEqual(await f.hub.answerAsk(a.key, 'p1', { option: 'allow-once' }), { already: true });
  b.session.emit([{ type: 'turn.end', turn: 2, parentCallId: 'sub' }]);
  assert.equal((await f.asks(b.key)).length, 1);
  await f.hub.close(b.key);
  assert.deepEqual(await f.hub.answerAsk(b.key, 'p1', { option: 'allow-once' }), { already: true });
  assert.deepEqual(f.told, []);
});

test('an ACP agent such as DSH on a computer asks permissions with its own option ids', async t => {
  const f = await host(t), { key, session } = await f.open('acp:dsh');
  session.emit([{ type: 'permission.request', request: { requestId: 'edit:1', toolName: 'Edit src/app.ts', callId: 'edit', displayName: 'Edit src/app.ts', command: 'src/app.ts\n+ new line', options: [{ id: 'proceed', kind: 'allow-once', label: 'Allow' }, { id: 'proceed-always', kind: 'allow-always', label: 'Allow for this session' }, { id: 'cancel', kind: 'reject', label: 'Reject' }] } }]);
  const [ask] = await f.asks(key);
  assert.deepEqual([ask.title, ask.text, ask.options.map(({ id }) => id)], ['Edit src/app.ts', 'src/app.ts\n+ new line', ['proceed', 'proceed-always', 'cancel']]);
  await f.hub.answerAsk(key, 'edit:1', { option: 'proceed-always' });
  assert.deepEqual(f.told, [['permission', 'edit:1', { kind: 'allow-always', optionId: 'proceed-always' }]]);
});

test('the host shows only waiting status in its hive feed, and takes them out again; a host without any says nothing new', async t => {
  const f = await host(t), { key, session } = await f.open('claude'), quiet = await f.open('codex');
  const latest = async () => {
    await sleep(300);
    return [...f.hub.node.feed('hive').entries.values()].map(([, body]) => body.here).filter(Boolean).at(-1).sessions;
  };
  session.emit([{ type: 'permission.request', request: bash }]);
  const rows = await latest();
  assert.equal(rows.find(row => row.agent === 'claude').waiting, true); assert.ok(rows.every(row => !('asks' in row) && !('key' in row)));
  await f.hub.answerAsk(key, 'p1', { option: 'reject' });
  assert.equal((await latest()).find(row => row.agent === 'claude').waiting,false);
});
