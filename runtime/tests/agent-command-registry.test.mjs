import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm, stat } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setImmediate } from 'node:timers/promises';
import { Transcript } from '../agent-host/lib/tui/transcript.js';

const picture = { mediaType: 'image/png', base64: 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==' };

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

  async function openPanel(f, command) {
    const { panel } = await f.send('/pua/' + command);
    assert.ok(panel, command);
    const request = { ...panel };
    async function step(action, values) {
      const result = await f.hub.panel(f.key, { ...request, action, values });
      request.ticket = result.ticket;
      return result.schema ?? result;
    }
    return { step, initial: await step() };
  }

  test(root + ' image goal uses durable native references, UTF-8 offsets and one submission, and cleans up on failure', async t => {
    const { goalImages } = await import('../' + root + '/lib/agents/harnesses/codex/goal-images.js');
    const home = await temporary(t);
    const objectives = [];
    const goals = { set: objective => objectives.push(objective) };
    const { hub, key, sent } = await fixture(t, { images: {}, goals }, { goalImages: () => goalImages({ CODEX_HOME: home }) });
    const input = { text: '/goal 实现  并检查', clientMessageId: 'one',
      images: [{ ...picture, mark: [Buffer.byteLength('/goal 实现 '), 1] }] };
    assert.equal((await hub.submit(key, input)).accepted, true);
    await hub.submit(key, input);
    assert.equal(objectives.length, 1);
    const path = /^实现 image file: (.+\.png) 并检查$/.exec(objectives[0])[1];
    assert.equal((await stat(path)).mode & 0o777, 0o600);
    const send = text => hub.submit(key, { text, clientMessageId: randomUUID(), images: [picture] });
    await send('/pua:goal 参考图');
    assert.match(objectives[1], /^参考图\n\nReferenced image files:\n- \[Image #1\]: /);
    await send('/goal ' + '图'.repeat(4000));
    const file = /at (.+goal-objective.md) before/.exec(objectives[2])[1];
    assert.match(await readFile(file, 'utf8'), /image-1\.png/);
    for (const name of ['/goal clear','/pua:goal pause','/model']) assert.equal((await send(name)).code,'command-input');
    goals.set = () => { throw Error('Refused goal'); };
    assert.equal((await send('/goal denied')).reason, 'Refused goal');
    assert.equal((await readdir(join(home, 'attachments'))).length, 3);
    assert.deepEqual(sent, []);
    await hub.close(key);
    assert.equal((await readFile(path)).toString('base64'), picture.base64);
  });

  test(root + ' native commands take priority over app shortcuts for pictures, text-only goal APIs decline them', async t => {
    const f = await fixture(t, { images: {}, goals: { set: assert.fail }, commands: { list: () =>
      [{ name: 'goal' }, { name: 'model' }, { name: 'extension', aliases: ['ex'], acceptsImages: false }] } });
    const calls = [];
    f.session.submit = async input => {
      calls.push([input.text, Buffer.from(await input.images[0].read()).toString('base64')]);
      return { accepted: true };
    };
    const send = text => f.hub.submit(f.key, { text, clientMessageId: randomUUID(), images: [picture] });
    for (const name of ['/goal foo','/model bar']) assert.equal((await send(name)).accepted, true);
    for (const name of ['/extension','/ex']) assert.match((await send(name)).reason, /does not accept images/);
    assert.deepEqual(calls, [['/goal foo',picture.base64], ['/model bar',picture.base64]]);
    assert.match((await send('/pua:goal foo')).reason, /text-only/);
  });

  test(root + ' rewind previews only current parent anchors and withdraw uses the selected pending ID', async t => {
    const calls = [];
    const f = await fixture(t, {
      rewind: {
        preview: async id => ({ filesChanged: [id + '.txt'] }),
        async rewind(id, mode) {
          calls.push([id,mode]);
          return { kind: 'rewound', session: { sessionId: 'branch' }, files: { filesChanged: ['test.txt'] } };
        },
      },
      pendingRetraction: { remove: id => calls.push(id) },
    });
    const user = anchor => ({ type:'user.message', anchor, id:anchor, text:anchor });
    f.emit([user('old'), {type:'session.reset'}, user('kept'), { ...user('nested'), parentCallId:'child' }]);
    const joined = f.hub.attach(f.key, () => {});
    assert.equal(joined.events.some(e => e.text === 'old'), false);
    joined.detach();
    assert.equal((await f.hub.commands(f.key)).find(c => c.name === 'pua/rewind').source, 'pua');
    const rewind = await openPanel(f, 'rewind');
    const prompts = rewind.initial.components.find(c => c.id === 'prompt').options;
    assert.deepEqual(prompts, ['1 · kept']);
    const preview = await rewind.step('preview', { prompt: prompts[0], mode:'both' });
    assert.equal(preview.components[1].text,'kept.txt');
    assert.ok(preview.actions[0].confirm);
    assert.deepEqual(calls, []);
    assert.equal((await rewind.step('apply', {})).components[1].text,'branch');
    f.emit([{type:'pending.changed', items:[{id:'q',text:'queue'},{id:'s',text:'active',placement:'steer'}]}]);
    const withdraw = await openPanel(f, 'withdraw');
    assert.deepEqual(withdraw.initial.components[0].options, ['1 · queue']);
    assert.equal((await withdraw.step('withdraw', {queued:'1 · queue'})).notice,'Withdrawn');
    assert.deepEqual(calls,[['kept','both'],'q']);
    assert.deepEqual(f.sent, []);
  });

  test(root + ' App Server panels use thread-scoped structured requests, selected IDs and separate queue ordering', async t => {
    const { policy } = await import('../' + root + '/lib/agents/harnesses/codex/adapter.js');
    const calls = [];
    const api = { threadId: 'main', version:'0.177.4', async call(method, params) {
      calls.push([method, params]);
      switch (method) {
        case 'thread/search': return { data: [{ thread:{id:'found'}, snippet: 'snippet' }], nextCursor: 'next' };
        case 'thread/queue/add': return {queuedSubmission:{id:'already-started'}};
        case 'thread/queue/list': return { data: ['first','second'].map(id => ({id, input:[{type:'text', text:id}]})) };
        case 'threadSection/list': return {data:[{id:'x',name:'Test'}]};
        case 'thread/attachment/list': return { data: [{attachmentType:'test', identityKey:'key', payload:{ok:true}}] };
        case 'thread/memory/read': return { summary:'Memory' };
        case 'memory/status': return {v2ConsolidatedThreads:3};
        case 'mcpServerStatus/list': return {data:[{name:'s',resources:[{uri:'doc://test'}],resourceTemplates:[]}]};
        case 'mcpServer/resource/read': return {contents:[{uri:params.uri,text:'sample'}]};
        case 'hooks/list': return {data:[{cwd:'/',errors:[],warnings:[],hooks:[]}]};
        case 'app/list': return {data:[{name:'Local',isAccessible:true,isEnabled:true}]};
        case 'skills/list': return {data:[{errors:[],skills:[{name:'foo',path:'/skill',enabled:true}]}]};
        default: return {};
      }
    } };
    const f = await fixture(t, {native:api}, {panels:policy.panels});
    const queue = await openPanel(f, 'server-queue');
    await queue.step('front',{item:'2 · second'});
    assert.deepEqual(calls.at(-2),['thread/queue/reorder',{threadId:'main',queuedSubmissionIds:['second','first']}]);
    await queue.step('edit',{item:'2 · second'});
    await queue.step('save',{body:'edited'});
    assert.equal(calls.at(-2)[1].queuedSubmissionId,'second');
    const edit = await queue.step('new',{item:'1 · first'});
    assert.match(edit.actions[0].confirm,/immediately/);
    assert.match((await queue.step('save',{body:'new'})).notice,/no longer waiting/);
    const search = await openPanel(f, 'search');
    assert.equal((await search.step('all',{query:'test'})).components[0].rows[0][1],'snippet');
    await search.step('next',{item:'1 · found'});
    assert.equal(calls.at(-1)[1].cursor,'next');
    const sections = await openPanel(f, 'sections');
    await sections.step('move',{section:'Test · x'});
    assert.deepEqual(calls.at(-2),['thread/section/move',{sectionId:'x',threadId:'main'}]);
    const attachments = await openPanel(f, 'thread-attachments');
    assert.deepEqual(JSON.parse((await attachments.step('view',{item:'test · key'})).components[0].text),{ok:true});
    const resources = await openPanel(f,'resources');
    assert.equal((await resources.step('read',{item:'s · doc://test'})).components[0].text,'sample');
    for (const name of ['memory','apps','hooks','skills']) assert.ok((await openPanel(f,name)).initial.components.length);
    assert.deepEqual(calls.find(([op]) => op === 'hooks/list')[1],{threadId:'main'});
    assert.deepEqual(f.sent, []);
  });

  test(root + ' built-in sections and missing or duplicate attachments report native restrictions', async t => {
    const { policy } = await import('../' + root + '/lib/agents/harnesses/codex/adapter.js');
    const api = { threadId:'test', version:'0.180.0', async call(method, params) {
      if (method === 'threadSection/list') return {data:[{name:'Pinned',id:'reserved'}]};
      if (method === 'thread/attachment/list') return {data:[]};
      if (method === 'thread/attachment/add' && params.identityKey === 'repeat') return {outcome:'existing'};
      const error = method === 'threadSection/update' ? 'the built-in pinned section cannot be renamed' : 'thread not found: test';
      throw Object.assign(Error(error), {code:-32602});
    } };
    const f = await fixture(t, {native:api}, {panels:policy.panels});
    const sections = await openPanel(f,'sections');
    await sections.step('rename',{section:'Pinned · reserved'});
    assert.match((await sections.step('save',{name:'Other'})).notice, /Pinned/);
    for (const [identity, expected] of [['repeat', /already exists/], ['new', /saved conversation/]]) {
      const attachments = await openPanel(f,'thread-attachments');
      await attachments.step('new',{});
      assert.match((await attachments.step('add',{type:'document',identity,payload:'{}'})).notice, expected);
    }
  });

  test(root + ' SDK operations ask before invalidating the prompt cache and require actual query methods', async t => {
    const { policy } = await import('../' + root + '/lib/agents/harnesses/claude/adapter.js');
    const calls = [];
    const query = () => ({
      async backgroundTasks() { return true; },
      async reloadPlugins(opts) {
        calls.push(opts);
        return opts.holdOnCacheImpact ? { held:true } : { plugins:[{name:'local'}] };
      },
    });
    const f = await fixture(t, {native:{query}}, {panels:policy.panels});
    const reload = await openPanel(f,'reload-components');
    assert.deepEqual(reload.initial.actions.map(a => a.id),['reloadPlugins']);
    assert.ok((await reload.step('reloadPlugins',{})).actions[0].confirm);
    assert.equal((await reload.step('force',{})).components[0].text,'local');
    assert.deepEqual(calls.map(c => c.holdOnCacheImpact),[true,false]);
    const background = await openPanel(f,'background');
    assert.ok((await background.step('move',{})).closed);
  });

  test(root + ' nested native commands round-trip while paths remain plain input', async t => {
    const f = await fixture(t, { commands: { list: async () => [{ name: 'team/review', aliases: ['team/r'] }] } });
    assert.deepEqual((await f.hub.commands(f.key)).map(c => c.name), ['team/review', 'team/r']);
    await f.send('/team/r first');
    await f.send('/tmp/path hello');
    assert.deepEqual(f.sent.map(([text]) => text), ['/team/review first', '/tmp/path hello']);
  });

  test(root + ' native commands win collisions and review comments do not grant approval rights', async t => {
    const artifact = { id: 'item', version: '1', text: 'Notes' };
    const review = { list: async () => [artifact], read: async () => artifact, feedback: () => 'comment' };
    const f = await fixture(t, { commands: { list: async () => [{ name: 'same' }] } },
      { commands: () => [{ name: 'same', aliases: ['masked'], review }, { name: 'notes', review }],
        events: { plan: { label: 'Plan' } } });
    assert.deepEqual((await f.hub.commands(f.key)).map(c => c.name), ['same', 'notes']);
    await f.send('/same native');
    assert.equal(f.sent[0][0], '/same native');
    const { review: receipt } = await f.send('/notes');
    const request = action => f.hub.review(f.key, { ...receipt, artifact: 'item', revision: '1', action });
    const { item } = await request('read');
    assert.equal(item.canComment, true);
    assert.equal(item.commentMessage, true);
    assert.equal(item.canDecide, false);
    await assert.rejects(request('approve'), { code: 'unsupported' });
    await assert.rejects(request('reject'), { code: 'unsupported' });
    assert.equal(f.sent.length, 1);
    f.emit([{ type: 'assistant.message', nativeKind: 'plan', text: 'Do it' },
      { type: 'user.message', source: 'injected', label: 'Hook', text: 'Info' }]);
    assert.deepEqual(f.events.slice(-2).map(e => [e.type, e.label]), [['native.message', 'Plan'], ['native.message', 'Hook']]);
  });

  test(root + ' opens a private review, sends real feedback once and guards concurrent decisions', async t => {
    let version = 'v1';
    const artifact = () => ({ id: 'plan.md', version, text: 'Private artifact' });
    const review = { list: async () => [artifact()], read: async () => artifact(),
      async decide(item, action, comment) {
        if (version === 'v3') return { accepted:true };
        if (f.session.status === 'running') throw Object.assign(Error(), { code:'review-busy' });
        return { accepted:true, decision:action };
      },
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
    assert.equal(sent.length, 1);
    await request('reject', {revision:version, comment:'missing tests'});
    assert.equal(sent.length, 1);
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
      assert.equal(caps.commands[0].name, 'status');
      assert.equal(caps.commands[0].invocation, undefined);
      assert.equal(caps.commands.at(-1).aliasOf, 'status');
    }
    assert.equal(reads, 1);
    assert.equal((await send('/locked')).reason, 'Sign in first.');
    assert.equal((await send('/btw x')).code, 'unknown-command');
    await send('/st 42');
    await send('/status x');
    await send('/home/user/notes.md please read');
    assert.deepEqual(await hub.commands(key), [{ name: 'third' }]);
    assert.equal((await send('/status x')).code, 'unknown-command');
    assert.deepEqual(sent.map(row => row[0]), ['/status 42', '/status x', '/home/user/notes.md please read']);
    assert.deepEqual(f.events.filter(e => e.type === 'commands.changed').at(-1).commands, [{ name: 'third' }]);
  });

  test(root + ' only advertised side commands run, and no auxiliary model call follows a turn', async t => {
    let requests = 0;
    const f = await fixture(t, { sideQuery: { ask() { requests++; } },
      commands: { list: async () => [{name:'btw', aliases:['side']}] } });
    await f.send('/side hello');
    assert.deepEqual(f.sent.map(([text])=>text), ['/btw hello']);
    f.turn(1);
    await setImmediate();
    assert.equal(requests, 0);
    assert.equal((await f.send('/artifact')).code, 'unknown-command');
    await assert.rejects(f.hub.organize('peer', f.sessionId, { action:'fork', value:'Clone' }), {code:'unsupported'});
    assert.equal(f.sent.length, 1);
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

}

test('a side command can span a main turn boundary in the TUI', () => {
  const transcript = new Transcript();
  transcript.apply({ events: [
    { type: 'command.started', id: 'q', name: 'side' },
    { type: 'turn.start', turn: 3 },
    { type: 'command.result', id: 'q', name: 'side', text: 'ready' },
  ] });
  assert.deepEqual(transcript.rows, [{ kind: 'command', text: '/side\n\nready' }]);
});

test('AGY reviews only native user-facing artifacts in this session without simulating approval', async t => {
  const { policy } = await import('../agent-host/lib/agents/harnesses/agy/adapter.js');
  const { CommandRegistry } = await import('../agent-host/lib/agents/command-registry.js');
  const { mkdir, symlink, writeFile } = await import('node:fs/promises');
  const sessionId = randomUUID(), HOME = await temporary(t);
  const root = join(HOME, '.gemini/antigravity-cli/brain', sessionId);
  const capabilities = policy.acpExtension({}).capabilities({
    init: { agentInfo: { name: 'Antigravity ACP Server' } }, env: { HOME }, sessionId,
  });
  const registry = new CommandRegistry({ instanceId: 'i', session: { capabilities } }, policy, () => {}, new Map());
  t.after(() => registry.close());
  const { review } = await registry.dispatch({ text: '/artifact' });
  assert.equal(registry.list().find(c => c.name === 'artifact').source, undefined);
  const list = async () => (await registry.review({ ...review, action: 'list' })).items;
  assert.deepEqual(await list(), []);
  await mkdir(root, { recursive: true });
  for (const name of ['plan.md','private.md','link.md','missing','bad']) {
    await writeFile(join(root, name + '.metadata.json'), name === 'bad' ? '{' :
      JSON.stringify({ userFacing: name !== 'private.md', summary: 'Plan', requestFeedback: true }));
  }
  await symlink(join(root,'private.md'), join(root,'link.md'));
  for (const name of ['plan.md','private.md','unrelated']) await writeFile(join(root,name), '# Plan');
  const items = await list();
  assert.deepEqual(items.map(i => i.id), ['plan.md']);
  assert.equal(items[0].canDecide, false);
  assert.equal(items[0].canComment, false);
  const read = artifact => registry.review({ ...review, action: 'read', artifact });
  for (const name of ['../plan.md','link.md','private.md','unrelated']) await assert.rejects(read(name));
  const { item } = await read('plan.md');
  assert.equal(item.text, '# Plan');
  assert.equal(item.revision, items[0].revision);
  await writeFile(join(root,'plan.md'), 'new');
  assert.notEqual((await read('plan.md')).item.revision, item.revision);
});
