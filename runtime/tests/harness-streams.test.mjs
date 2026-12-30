import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { test } from 'node:test';
import * as zlib from 'node:zlib';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { HarnessRegistry } from '../agent-host/lib/agents/harness-registry.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';
import * as vendor from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';

async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), 'pua-harness-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  return dir;
}

const text = text => ({ type: 'text', text });
const user = (messageId, value) => ({ sessionUpdate: 'user_message_chunk', messageId, content: text(value) });
const reply = value => ({ sessionUpdate: 'agent_message_chunk', content: text(value) });

async function replay(t, updates, backend = 'probe') {
  const dir = await fixture(t);
  const agent = join(dir, 'agent.cjs');
  await writeFile(agent, `
    const send = msg => console.log(JSON.stringify({ jsonrpc: '2.0', ...msg }));
    require('node:readline').createInterface({ input: process.stdin }).on('line', line => {
      const { id, method, params } = JSON.parse(line);
      if (method === 'initialize') {
        const caps = params.clientCapabilities;
        if (!caps.plan || !caps.session.notices || !caps.session.compaction || !caps.subagents) process.exit(3);
        return send({id, result: {protocolVersion:1, agentCapabilities: { loadSession: true }}});
      }
      if (method === 'session/load') {
        for (const { session, ...update } of ${JSON.stringify(updates)})
          send({method:'session/update', params: {sessionId: session || params.sessionId, update}});
      }
      send({id, result:{}});
    });
  `);
  const hub = new AgentHub({ dataRoot: dir, load: async () => ({ ...vendor,
    ACP_PRESETS: [{ key: backend, label: 'Test', command: process.execPath, args: [agent] }],
  }) });
  t.after(() => hub.dispose());
  const key = await hub.start({ backendId: 'acp:' + backend, target: { kind: 'resume', sessionId: 'main', cwd: dir } });
  const events = [];
  const log = new Transcript();
  const seed = hub.attach(key, () => {});
  events.push(...seed.events);
  log.apply(seed);
  return { events, log, hub, key };
}

test('ACP IDs split consecutive prompts and retain each assistant message boundary', async t => {
  const { events } = await replay(t, [
    user('a','A'), user('a','1'), user('b','B'), user('b','2'),
    { ...reply('one'), messageId: 'c' }, { ...reply('two'), messageId: 'd' },
  ]);
  assert.deepEqual(events.filter(e => e.type === 'user.message').map(e => [e.id,e.text]), [['a','A1'],['b','B2']]);
  assert.deepEqual(events.filter(e => e.type === 'assistant.message').map(e => e.blocks[0].text), ['one','two']);
});

test('ACP typed plans, removal, inter-session relay, notice and compaction patch by identity', async t => {
  const plan = (id, content) => ({ sessionUpdate: 'plan_update',
    plan: { type: 'items', planId: id, entries: [{ content, status: 'pending' }] } });
  const remove = planId => ({ sessionUpdate: 'plan_removed', planId });
  const { log, events } = await replay(t, [
    plan('one','first'), plan('two','second'), plan('one','revised'), remove('two'), remove('one'),
    { sessionUpdate: 'plan_update', plan: { type: 'markdown', planId: 'm', content: 'Outline' } },
    remove('m'),
    { sessionUpdate: 'session_message', messageId: 'r', senderSessionId: 'main', recipientSessionId: 'next' },
    { sessionUpdate: 'session_message_chunk', messageId: 'r', content: text('probe') },
    { sessionUpdate: 'compaction_update', compactionId:'1', status: 'in_progress' },
    { sessionUpdate: 'compaction_summary_chunk', compactionId:'1', content: text('part A') },
    { sessionUpdate: 'notice', severity: 'info', title: 'Message', description: 'Info' },
    { sessionUpdate: 'compaction_summary_chunk', compactionId:'1', content: text('part B') },
    { sessionUpdate: 'compaction_update', compactionId:'1', status: 'completed' },
  ]);
  assert.deepEqual(events.filter(e => e.type === 'todo.write').map(e => e.items.map(i => i.content)),
    [['first'],['first','second'],['revised','second'],['revised'],[]]);
  assert.ok(!log.rows.some(r => r.items?.length || r.text.includes('Outline')));
  assert.deepEqual(log.rows.filter(r => r.text).map(r => r.text),
    ['main → next · probe · observed','Context compacted\npart Apart B','Message\nInfo']);
});

test('ACP child text and configuration never mutate the parent transcript or catalog', async t => {
  const { log, hub, key } = await replay(t, [
    { sessionUpdate: 'available_commands_update', availableCommands: [{ name: 'team/inspect' }] },
    { sessionUpdate: 'subagent_update', sessionId: 'lane', state: { state: 'running' }, title: 'Child' },
    { session: 'lane', ...reply('child-only') },
    { session: 'lane', sessionUpdate: 'available_commands_update', availableCommands: [{ name: 'private' }] },
    { sessionUpdate: 'subagent_update', sessionId: 'lane', state: { state: 'idle' } },
    reply('root-only'),
  ]);
  assert.equal(log.lanes.get('acp:lane').rows.find(r => r.kind === 'assistant').text, 'child-only');
  assert.deepEqual(log.rows.filter(r => r.kind === 'assistant').map(r => r.text), ['root-only']);
  assert.deepEqual((await hub.commands(key)).map(c => c.name), ['team/inspect']);
  assert.equal(hub.busy, false);
});

test('OpenCode private child annotation selects a distinct lane', async t => {
  const { log } = await replay(t, [
    reply('main'), { ...reply('private'), _meta: { 'opencode/child-session': 'abc' } }, reply(' reply'),
  ], 'opencode');
  assert.equal(log.lanes.get('acp:abc').rows.find(r => r.kind === 'assistant').text, 'private');
  assert.deepEqual(log.rows.filter(r => r.kind === 'assistant').map(r => r.text), ['main reply']);
});

test('Codex backend retains every input part and its plugin renders independent function outputs', async t => {
  const cwd = await fixture(t);
  const items = [
    { id: 'prompt', type: 'userMessage', content: [text('A'),text('B'),{ type:'mention', path:'file' },text('C')] },
    { id: 'result', type: 'functionCallOutput', name:'search', namespace:'tools',
      output:[{ type:'input_text', text:'one' },{ type:'input_text', text:'two' }] },
  ];
  const turns = [{ id:'a', startedAt:1700000000, status:'completed', items }];
  const hub = {
    async call(method) { return method === 'thread/resume' ? { thread:{id:'t',turns}, initialTurnsPage:{data:turns,nextCursor:null} } : {}; },
    attach() { return () => {}; }, onGlobalRequest() {}, onGlobal() { return () => {}; },
  };
  const session = await vendor.codexBackend.open({ kind:'resume', sessionId:'t', cwd },
    { cwd, locale: () => 'en', debug() {}, sharedCodex:async () => ({ hub, release() {} }) },
    { executable:{ path:'codex',version:'0.180.0' }, env:{ HOME:cwd } });
  t.after(() => session.dispose());
  const registry = new HarnessRegistry([]);
  const log = new Transcript();
  log.apply({ events: registry.normalize('codex', await session.history()) });
  assert.equal(log.firstPrompt, 'AB@fileC');
  assert.equal(log.rows.find(r => r.name === 'tools.search')?.text, 'one\ntwo');
});

test('DSH reads native compressed or plain logs after Host restart without replaying context or duplicating upstream messages', async t => {
  const home = await fixture(t);
  const { replayDsh } = await import('../agent-host/lib/agents/harnesses/dsh/history.js');
  const rows = [
    { type:'session',id:'s',cwd:home,version:4 },
    { type:'turn/start', seq:1, data:{turn:1} },
    { type:'user/message', seq:2, data:{source:{kind:'runtime-context'},content:[text('hidden')]} },
    { type:'user/message', seq:3, data:{source:{kind:'user'},content:[text('one'),text('two')]} },
    { type:'assistant/message', seq:4, data:{turn:1,message:{content:[text('answer')]}} },
    { type:'turn/end', seq:5, data:{turn:1,reason:{kind:'completed'}} },
  ];
  const dir = join(home,'sessions','--project--','s');
  await mkdir(dir,{recursive:true});
  for (const compressed of [false, true]) {
    const file = join(dir,'session.v4.jsonl' + (compressed ? '.zstd' : ''));
    const frames = rows.map(row => Buffer.from(JSON.stringify(row)+'\n'));
    await writeFile(file, Buffer.concat(compressed ? frames.map(f => zlib.zstdCompressSync(f)) : frames));
    const { events } = await replayDsh([{type:'session.ready'}], 's',home);
    assert.deepEqual(events.map(e => e.type), ['session.ready','turn.start','user.message','assistant.message','turn.end']);
    assert.equal(events[2].text,'onetwo');
    assert.equal(events[3].blocks[0].text,'answer');
    assert.deepEqual((await replayDsh(events,'s',home)).events, events);
    await rm(file);
  }
});

test('ACP plan snapshots clear, and standard tools, reasoning and usage reach the Host', async t => {
  const { events, log } = await replay(t, [
    user('q','hello'),
    {sessionUpdate:'agent_thought_chunk',content:text('thinking')},
    {sessionUpdate:'plan',entries:[{content:'work',priority:'high',status:'pending'}]},
    {sessionUpdate:'tool_call',toolCallId:'read',title:'Read',kind:'read',status:'in_progress'},
    {sessionUpdate:'tool_call_update',toolCallId:'read',status:'completed',content:[{type:'content',content:text('file')}]},
    {sessionUpdate:'plan',entries:[]},
    {sessionUpdate:'usage_update', used:13, size:100},
    {sessionUpdate:'session_info_update',title:'New title'},
  ]);
  for (const type of ['tool.call','tool.result','assistant.message','session.title','context.usage'])
    assert.ok(events.some(e => e.type === type), type);
  assert.deepEqual(events.filter(e => e.type === 'todo.write').map(e => e.items.length), [1,0]);
  assert.ok(!log.rows.some(row => row.items?.length));
});

test('URL elicitation belongs to its session and closes only after the matching completion', async () => {
  const { acpForms } = await import('../agent-host/lib/agents/acp-forms.js');
  const events = [];
  const forms = acpForms(batch => events.push(...batch), id => 'acp:' + id);
  const request = { mode:'url', url:'https://example.test/login', elicitationId:'x', sessionId:'child', message:'Sign in' };
  assert.deepEqual(await forms.ask({...request, url:'file:///tmp/private'}), {action:'decline'});
  const result = forms.ask(request);
  assert.equal(events[0].parentCallId, 'acp:child');
  forms.finish(events[0].request.requestId, { answers:[{selected:['I opened the link']}] });
  assert.deepEqual(await result, {action:'accept'});
  forms.complete('other');
  assert.ok(forms.owns('x'));
  forms.complete('x');
  assert.equal(events.at(-1).type,'notice');
  assert.equal(forms.owns('x'), false);
});

test('ZCode uses only native task IDs, preserves independent shell work and refreshes revised prompts', async () => {
  const { extension } = await import('../agent-host/lib/agents/harnesses/zcode/session.js');
  const events = [], calls = [];
  const ext = extension(async () => ({}));
  const method = '_zcode/pendingBackgroundWork';
  const flags = {pendingBackgroundWork:method, rewind:true, turnState:['$/zcode/turnState']};
  const input = (mid,value) => ({ ...user(mid,value),_meta:{zcode:{mid}} });
  const apply = update => ext.update({method:'session/update',params:{update}}).events;
  apply(input('m','before'));
  let active = true;
  const {native, tasks, transcript} = await ext.capabilities({
    init:{agentInfo:{name:'zcode-acp-server'},agentCapabilities:{loadSession:true,_meta:{zcode:flags}}},
    emit: batch => events.push(...batch), state:{replayMeta:{hasMore:true,cursor:'p'}},
    readPage: (page, cursor) => [page[0].messageId, cursor],
    reload: async () => ({state:{replayMeta:{hasMore:false}},updates:[input('r','revised')]}),
    async request(rpc,params) {
      calls.push([rpc,params]);
      if (rpc === method) return {count:+active, callIds:active?['call']:[], tasks:[]};
      if (rpc === 'session/load_earlier') {
        ext.update({method:'session/update', params:{ update:{...input('past','older'),_meta:{zcode:{earlierPage:true,mid:'past'}}} }});
        return {replayMeta:{hasMore:false}};
      }
      if (rpc === 'session/cancelBackgroundTask') return {cancelled:true};
      return {ok:true};
    },
  });
  try {
    assert.deepEqual(await transcript.older(), ['past','p']);
    assert.equal(transcript.hasOlder(),false);
    assert.equal(await tasks.stop('call'),false);
    const task = (toolCallId,taskId) => ({sessionUpdate:'tool_call_update',toolCallId,_meta:{backgroundTask:{taskId}}});
    apply(task('call','native'));
    apply(task('shell','process'));
    await native.pending();
    assert.equal(await tasks.stop('native'), true);
    assert.deepEqual(calls.at(-1),['session/cancelBackgroundTask',{taskId:'native'}]);
    active = false;
    await native.pending();
    assert.deepEqual(events.filter(e => e.type === 'task.end').map(e => e.taskId), ['native']);
    await native.revise('m','after');
    assert.deepEqual(calls.at(-1),['session/edit_user_message',{messageId:'m',newText:'after'}]);
    ext.update({method:flags.turnState[0],params:{running:false}});
    await new Promise(resolve => setImmediate(resolve));
    assert.deepEqual([...native.handles],[['r','revised']]);
  } finally { ext.dispose(); }
});

test('AGY session details read native fields without exposing unrelated metadata or child activity', async () => {
  const { metadata, sessionInfo } = await import('../agent-host/lib/agents/harnesses/agy/session.js');
  const flags = metadata();
  const declaration = flags.capabilities({ init:{agentCapabilities:{_meta:{antigravity:{tier:true,turnUsage:true,autoReview:true}}}} });
  const [live] = sessionInfo(declaration.native);
  assert.deepEqual(live.panel.open().components.map(c => c.label), ['Status']);
  flags.update({params:{_meta:{antigravity:{tier:'Pro'}}}});
  assert.equal(live.panel.open().components[0].text, 'Pro');
  const extension = metadata();
  const { native } = extension.capabilities({ init:{_meta:{antigravity:{tier:'Pro',autoReview:false,unrelated:'skip'}}} });
  extension.update({sessionId:'s',params:{sessionId:'other',_meta:{antigravity:{tier:'Ignored'}}}});
  extension.update({sessionId:'s',params:{_meta:{antigravity:{turnUsage:{totalTokens:13}}}}});
  const [entry] = sessionInfo(native);
  const values = entry.panel.open().components;
  assert.deepEqual(values.map(c => c.label),['tier','autoReview','turnUsage']);
  assert.equal(values[0].text,'Pro');
  assert.equal(values[1].text,'false');
});

test('Codex in-place revert uses native turn IDs and reloads the authoritative retained prefix', async t => {
  const cwd = await fixture(t);
  const turns = ['new','old'].map(id => ({ id, status:'completed', startedAt:1700000000,
    items:[{type:'userMessage',id:id + '-u',content:[text(id)]}] }));
  const calls = [];
  let fail = false;
  const hub = {
    info:{userAgent:'codex/0.180.0'},
    async call(method, params) {
      calls.push([method, params]);
      if (method === 'thread/resume') return {thread:{id:'t'},initialTurnsPage:{data:turns}};
      if (method === 'thread/turns/list') {
        if (fail) throw new Error('unavailable');
        return {data:[turns[1]]};
      }
      return {};
    },
    attach() { return () => {}; }, onGlobalRequest() {}, onGlobal() { return () => {}; },
  };
  const session = await vendor.codexBackend.open({ kind:'resume', sessionId:'t', cwd },
    { cwd, locale: () => 'en', debug() {}, sharedCodex:async () => ({ hub, release() {} }) },
    { executable:{ path:'codex',version:'0.180.0' }, env:{ HOME:cwd } });
  t.after(() => session.dispose());
  const events = [];
  session.subscribe(batch => events.push(...batch));
  const prompts = (await session.history()).filter(e => e.type === 'user.message');
  await session.capabilities.native.revert(prompts.at(-1).anchor);
  assert.deepEqual(calls.find(([m]) => m === 'thread/revert')[1], {threadId:'t',beforeTurnId:'new'});
  assert.deepEqual(events.slice(events.findIndex(e => e.type === 'session.reset')).filter(e => e.type === 'user.message').map(e => e.text), ['old']);
  fail = true;
  await assert.rejects(session.capabilities.native.revert(prompts[0].anchor));
  assert.equal((await session.submit({text:'not sent'},'followup')).accepted,false);
});
