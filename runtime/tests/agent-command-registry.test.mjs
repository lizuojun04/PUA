import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, mkdtemp, rm, symlink, writeFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setImmediate } from 'node:timers/promises';
import { agyCommands } from '../agent-host/lib/agents/agy-artifacts.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';

async function temporary(t) {
  const dir = await mkdtemp(join(tmpdir(), 'pua-command-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  return dir;
}

for (const root of ['agent-host', 'bridge/pua-bridge']) {
  const { AgentHub } = await import('../' + root + '/lib/agents/hub.js');
  async function fixture(t, capabilities, policy) {
    const cwd = await temporary(t);
    const sent = [], events = [], mirror = [];
    const sessionId = randomUUID();
    let emit;
    const session = {
      ref: { backendId: 'peer', sessionId }, cwd, status: 'idle', capabilities,
      subscribe(f) { emit = f; return () => {}; },
      history: async () => [],
      async submit(input, placement) { sent.push([input.text, placement]); return { accepted: true }; },
      async dispose() {},
    };
    const adapter = {
      id: 'peer', policy, descriptor: { label: 'Peer' }, bundled: true, async open() { return session; },
      catalog: { list: async () => [{ id: sessionId, cwd, title: { text: 'Excerpt', source: 'prompt' } }] },
    };
    const hub = new AgentHub({ dataRoot: cwd, adapters: [adapter], load: async () => ({}) });
    t.after(() => hub.dispose());
    const key = await hub.start({ backendId: 'peer', target: { kind: 'create', cwd } });
    for (const log of [events, mirror]) hub.attach(key, frame => log.push(...frame.events ?? []));
    const send = (text, id = randomUUID(), placement) => hub.submit(key, { text, clientMessageId: id }, placement);
    const next = type => new Promise(resolve => {
      const sub = hub.attach(key, frame => {
        const item = frame.events?.find(e => e.type === type);
        if (item) { sub.detach(); resolve(item); }
      });
    });
    const turn = (turn, kind = 'completed') => emit([
      { type: 'user.message', text: 'Check an issue. More detail.', source: 'user', id: String(turn) },
      { type: 'turn.start', turn },
      { type: 'turn.end', turn, reason: { kind } },
    ]);
    return { hub, session, sessionId, key, emit, sent, send, events, mirror, next, turn };
  }

  test(root + ' opens a private review, sends real feedback once and guards concurrent decisions', async t => {
    let version = 'v1';
    const artifact = () => ({ id: 'plan.md', version, text: 'Private artifact' });
    const review = { list: async () => [artifact()], read: async () => artifact(),
      feedback: (item, action, comment) => [item.id, action, comment].join(' / ') };
    const f = await fixture(t, {}, { commands: () => [{ name: 'deliverables', review }] });
    const { hub, key, sent, events, mirror } = f;
    assert.equal((await hub.commands(key))[0].panel, 'review');
    const receipt = await f.send('/deliverables 1');
    assert.equal(receipt.review.number, 1);
    assert.equal((await f.send('/deliverables bogus')).accepted, false);
    assert.equal(sent.length, 0);
    assert.ok(!events.some(e => e.type.startsWith('command.')));
    const request = (action, options) => hub.review(key, { ...receipt.review, artifact: 'plan.md', action, ...options });
    const read = async () => (await request('read')).item;
    const first = await read();
    await assert.rejects(request('read', { instanceId: 'different' }), { code:'review-stale' });
    await assert.rejects(request('comment', { revision:first.revision, comment:'  ' }), { code:'bad-request' });
    await request('comment', { revision:first.revision, comment:'keep the first line' });
    assert.equal(sent[0][0], 'plan.md / comment / keep the first line');
    assert.equal((await read()).comments, 1);
    await assert.rejects(request('approve', { revision:first.revision }), { code:'review-stale' });
    const { revision } = await read();
    const results = await Promise.allSettled([request('approve', {revision}), request('reject', {revision})]);
    assert.deepEqual(results.map(r => r.status), ['fulfilled','rejected']);
    assert.equal((await request('list')).items[0].decision, 'approve');
    assert.equal(mirror.filter(e => e.type === 'review.changed').length, 2);
    assert.ok(!JSON.stringify(mirror).includes('Private artifact'));
    const approved = await read();
    await assert.rejects(request('reject', approved), { code:'review-stale' });
    version = 'v2';
    assert.equal((await read()).decision, undefined);
    await assert.rejects(request('approve', approved), { code:'review-stale' });
    f.session.status = 'running';
    await assert.rejects(request('approve', {revision:version}), { code:'review-busy' });
    f.session.status = 'idle';
    assert.equal(sent.length, 2);
    await request('reject', {revision:version, comment:'missing tests'});
    assert.equal(sent.at(-1)[0], 'plan.md / reject / missing tests');
    assert.equal((await read()).decision, 'reject');
    version = 'v3';
    f.session.submit = async () => ({accepted:false, dropped:true, reason:'denied'});
    await assert.rejects(request('approve', {revision:version}), {code:'review-refused'});
    assert.equal((await read()).decision, undefined);
  });

  test(root + ' shares discovery, resolves aliases and never submits a withdrawn or unknown slash command', async t => {
    const deferred = Promise.withResolvers();
    let reads = 0;
    const f = await fixture(t, { commands: {
      list() { reads++; return deferred.promise; },
      refresh: async () => [{ name: 'third' }],
    } });
    const { hub, key, send, emit, sent } = f;
    const observers = [hub.capabilities(key), hub.capabilities(key)];
    await setImmediate();
    emit([{ type: 'commands.changed', commands: [
      { name: '/status', aliases: ['st'], argumentHint: '<id>' },
      { name: 'locked', enabled: false, disabledReason: 'Sign in first.' },
    ] }]);
    deferred.resolve([{ name: 'stale' }]);
    for (const caps of await Promise.all(observers)) {
      assert.equal(caps.commands[0].invocation, 'agent:status');
      assert.equal(caps.commands.at(-1).aliasOf, 'status');
    }
    assert.equal(reads, 1);
    assert.equal((await send('/locked')).reason, 'Sign in first.');
    assert.equal((await send('/btw x')).code, 'unknown-command');
    await send('/st 42');
    await send('/agent:status x');
    await send('/home/user/notes.md please read');
    assert.deepEqual(await hub.commands(key), [{ name: 'third' }]);
    assert.equal((await send('/agent:status x')).code, 'unknown-command');
    assert.deepEqual(sent.map(row => row[0]), ['/status 42', '/status x', '/home/user/notes.md please read']);
    assert.deepEqual(f.events.filter(e => e.type === 'commands.changed').at(-1).commands, [{ name: 'third' }]);
  });

  test(root + ' side requests stay out of running turns, deduplicate, fan out and replay', async t => {
    const pending = Promise.withResolvers();
    const questions = [];
    const f = await fixture(t, { sideQuery: { ask(prompt) { questions.push(prompt); return pending.promise; } } });
    const { hub, key, session, send, sent, events, mirror, next } = f;
    session.status = 'working';
    assert.deepEqual((await hub.capabilities(key)).commands.map(c => c.name), ['side', 'btw']);
    const done = next('command.result');
    assert.deepEqual(await send('/btw hello', 'q', 'steer'), { accepted: true, command: true });
    await send('/btw hello', 'q', 'steer');
    assert.equal((await send('/side other')).code, 'command-busy');
    pending.resolve({ answer: '**answer**' });
    assert.match((await done).text, /answer/);
    assert.deepEqual(questions, ['hello']);
    assert.deepEqual(mirror, events);
    const transcript = new Transcript();
    transcript.apply(hub.attach(key, () => {}));
    assert.deepEqual(transcript.rows, [{ kind: 'command', text: '/btw\n\n> hello\n\n**answer**' }]);
    const again = next('command.result');
    await send('/side continue');
    await again;
    assert.match(questions[1], /hello[\s\S]*answer[\s\S]*continue/);
    assert.deepEqual(sent, []);
  });

  test(root + ' native aliases take precedence and an outstanding side request is aborted on close', async t => {
    let signal;
    const f = await fixture(t, {
      commands: { list: async () => [{ name: 'native', aliases: ['btw'] }] },
      sideQuery: { ask(_, options) { signal = options.signal; return new Promise(() => {}); } },
    });
    await f.send('/btw q');
    assert.deepEqual(f.sent, [['/native q', 'turn']]);
    await f.send('/side x');
    await f.hub.close(f.key);
    assert.ok(signal.aborted);
  });

  test(root + ' titles are generated once after success, replayed, and superseded by native and manual titles', async t => {
    let calls = 0;
    const f = await fixture(t, { sideQuery: { async ask() { calls++; return { answer: 'Generated' }; } } });
    const { key, hub, turn, next, sessionId } = f;
    turn(1, 'failed');
    assert.equal(calls, 0);
    const result = next('session.title');
    turn(2);
    assert.equal((await result).title, 'Generated');
    turn(3);
    assert.equal(calls, 1);
    assert.equal((await hub.sessions('peer'))[0].title, 'Generated');
    await hub.close(key);
    await hub.start({ backendId: 'peer', target: { kind: 'resume', sessionId } });
    assert.equal(hub.attach(key, () => {}).title, 'Generated');
    await hub.organize('peer', sessionId, { action: 'rename', value: 'User' });
    assert.equal((await hub.sessions('peer'))[0].title, 'User');
  });

  test(root + ' native titles persist when the catalog has only a prompt, and suppress title queries', async t => {
    let calls = 0;
    const f = await fixture(t, { generateTitle: async () => { calls++; return 'Wrong'; } });
    f.emit([{ type: 'session.title', source: 'auto', title: 'Native' }]);
    f.turn(1);
    assert.equal(calls, 0);
    await f.hub.close(f.key);
    assert.equal((await f.hub.sessions('peer'))[0].title, 'Native');
  });

  test(root + ' naming failures use the first request without failing the turn', async t => {
    const f = await fixture(t, { sideQuery: { ask: async () => { throw Error('No quota'); } } });
    const title = f.next('session.title');
    f.turn(1);
    assert.equal((await title).title, 'Check an issue');
    assert.deepEqual(f.sent, []);
  });

  test(root + ' disabled and stale queued commands never become ordinary messages', async t => {
    const f = await fixture(t, { commands: { list: async () => [{ name: 'later' }] } });
    f.session.queueInHub = true;
    f.session.status = 'running';
    const received = await f.send('/later x', 'late', 'steer');
    assert.equal(received.accepted, true);
    assert.ok(f.events.some(event => event.type === 'pending.changed' && event.items[0]?.id === 'late'));
    f.emit([{ type: 'commands.changed', commands: [] }]);
    f.session.status = 'idle';
    const dropped = f.next('pending.changed');
    f.emit([{ type: 'session.status', status: 'idle' }]);
    assert.deepEqual((await dropped).dropped, ['late']);
    assert.deepEqual(f.sent, []);
  });

  test(root + ' delayed generation cannot override a native rename or a user edit', async t => {
    const deferred = Promise.withResolvers();
    const f = await fixture(t, { generateTitle: () => deferred.promise });
    f.turn(1);
    f.emit([{ type: 'session.title', title: 'From harness' }]);
    deferred.resolve('Too late');
    await setImmediate();
    assert.equal((await f.hub.sessions('peer'))[0].title, 'From harness');
    await f.hub.organize('peer', f.sessionId, { action: 'rename', value: 'Manual' });
    f.emit([{ type: 'session.title', title: 'Native retry' }]);
    assert.equal(f.hub.attach(f.key, () => {}).title, 'Manual');
    assert.equal(f.mirror.filter(e => e.type === 'session.title').at(-1).title, 'Manual');
  });
}

test('artifact reader scopes numbered choices to published regular files of the active session', async t => {
  const home = await temporary(t);
  const sessionId = randomUUID();
  const dir = join(home, '.gemini', 'antigravity-cli', 'brain', sessionId);
  assert.deepEqual(agyCommands({ ref: { sessionId: '../x' } }, home), []);
  const [artifact] = agyCommands({ ref: { sessionId } }, home);
  assert.deepEqual(await artifact.review.list(), []);
  await mkdir(dir, { recursive: true });
  for (const name of ['notes.md', 'task.md', 'task.md.metadata.json', 'plan.md', 'plan.md.metadata.json', 'private.md.metadata.json'])
    await writeFile(join(dir, name), name.endsWith('.json') ? '{"requestFeedback":true}' : name + ' content');
  await symlink('notes.md', join(dir, 'private.md'));
  await writeFile(join(dir, 'hidden.md'), 'private');
  await writeFile(join(dir, 'hidden.md.metadata.json'), '{"userFacing":false}');
  const choices = await artifact.review.list();
  assert.deepEqual(choices.map(i => i.id), ['plan.md','task.md']);
  assert.equal(choices[0].requested, true);
  const item = await artifact.review.read('task.md');
  assert.equal(item.text, 'task.md content');
  assert.match(artifact.review.feedback(item, 'approve', ''), /approve this artifact/);
  assert.match(artifact.review.feedback(item, 'reject', '不要执行'), /reject this artifact[\s\S]*不要执行/);
  await assert.rejects(artifact.review.read('../notes.md'), {code:'review-stale'});
  await writeFile(join(dir, 'task.md'), 'different');
  assert.notEqual((await artifact.review.read('task.md')).version, item.version);
});

test('a side command can span a main turn boundary in the TUI', () => {
  const transcript = new Transcript();
  transcript.apply({ events: [
    { type: 'command.started', id: 'q', name: 'side' },
    { type: 'turn.start', turn: 3 },
    { type: 'command.result', id: 'q', name: 'side', text: 'ready' },
  ] });
  assert.deepEqual(transcript.rows, [{ kind: 'command', text: '/side\n\nready' }]);
});
