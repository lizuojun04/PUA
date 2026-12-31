import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { setTimeout as wait } from 'node:timers/promises';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';

async function isolated(t, executable, config) {
  const saved = process.env;
  const home = await mkdtemp(join(tmpdir(),'pua-transport-'));
  process.env = { HOME:home, PATH:dirname(resolve(executable))+':'+saved.PATH,
    LANG:'C.UTF-8', SHELL:'/bin/sh', USER:'fixture', ...config };
  t.after(async () => {
    try { await hub?.dispose(); }
    finally {
      process.env = saved;
      await rm(home,{recursive:true,force:true});
    }
  });
  let hub;
  const {AgentHub} = await import('../agent-host/lib/agents/hub.js');
  hub = new AgentHub({dataRoot:join(home,'host')});
  return {hub,home};
}

test('Kimi hands off idle sessions to KAP and resumes the same ACP history', {
  skip:!process.env.KIMI_TEST_BIN, timeout:90000,
}, async t => {
  let continuation;
  const server = createServer(async (req,res) => {
    req.resume();
    if (continuation) {
      continuation.started.resolve();
      await continuation.proceed.promise;
    }
    res.writeHead(200,{'content-type':'text/event-stream'});
    for (const [delta,finish_reason] of [[{role:'assistant',content:'reply'},null],[{},'stop']])
      res.write('data: '+JSON.stringify({id:'a',object:'chat.completion.chunk',created:1,model:'lab',
        choices:[{index:0,delta,finish_reason}]})+'\n\n');
    res.end('data: [DONE]\n\n');
  }).listen(0,'127.0.0.1');
  t.after(() => server.close());
  await once(server,'listening');
  const {hub,home} = await isolated(t,process.env.KIMI_TEST_BIN,{
    KIMI_MODEL_PROVIDER_TYPE:'openai', KIMI_MODEL_NAME:'lab', KIMI_MODEL_API_KEY:'fixture',
    KIMI_MODEL_BASE_URL:'http://127.0.0.1:'+server.address().port+'/v1',
  });
  const key = await hub.start({backendId:'kimi',target:{kind:'create',cwd:home}});
  const {rename,steer,goalActions} = await hub.capabilities(key);
  assert.ok(rename && steer);
  assert.deepEqual(goalActions,['get','set','replace','pause','resume','clear']);
  let end;
  const events = [];
  hub.attach(key,frame => {
    events.push(...(frame.events ?? []));
    if (frame.events?.some(event => event.type === 'turn.end')) end.resolve();
  });
  async function input(text) {
    end = Promise.withResolvers();
    assert.ok((await hub.submit(key,{text,clientMessageId:text})).accepted);
    await end.promise;
  }
  await input('one');
  const through = events.find(e => e.type === 'assistant.message').attemptId;
  assert.ok(through);
  await input('two');
  await hub.rename(key,'A title');
  const fork = await hub.organize('kimi',key.split('/')[1],{action:'fork',value:'my branch',through});
  const child = await hub.start({backendId:'kimi',target:{kind:'resume',sessionId:fork.id,cwd:home}});
  const history = hub.attach(child,() => {}).events;
  assert.deepEqual(history.filter(e => e.type === 'user.message').map(e => e.text),['one']);
  await hub.goal(key,'set','test set',5000);
  await hub.goal(key,'replace','test replace');
  await hub.goal(key,'pause');
  continuation = { started: Promise.withResolvers(), proceed: Promise.withResolvers() };
  end = Promise.withResolvers();
  await hub.goal(key,'resume');
  await continuation.started.promise;
  await hub.goal(key,'pause');
  continuation.proceed.resolve();
  await end.promise;
  continuation = undefined;
  await hub.goal(key,'clear');
  const goals = events.filter(e => e.type === 'goal.change');
  assert.ok(goals.some(e => e.goal?.objective === 'test replace' && e.goal.phase === 'paused'));
  assert.ok(goals.some(e => e.goal?.objective === 'test replace' && e.goal.phase === 'active' && e.goal.budget.tokenBudget === 5000));
  assert.equal(goals.at(-1).operation,'clear');
  await input('three');
  assert.deepEqual((await hub.sessions('kimi')).map(s => s.title).sort(),['A title','my branch']);
});

for (const [backendId, bin, command] of [['opencode',process.env.OPENCODE_TEST_BIN,'look'],['kimi',process.env.KIMI_TEST_BIN,'write-goal']])
test(backendId + ' /' + command + ' retains the picture and streams the reply to the same ACP turn', {
  skip:!bin, timeout:60000,
}, async t => {
  const requests = [];
  const server = createServer(async (req,res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    requests.push(JSON.parse(body));
    res.writeHead(200,{'content-type':'text/event-stream'});
    for (const [delta,finish_reason] of [[{role:'assistant',content:'image reply'},null],[{},'stop']])
      res.write('data: '+JSON.stringify({id:'a',object:'chat.completion.chunk',created:1,model:'vision',
        choices:[{index:0,delta,finish_reason}]})+'\n\n');
    res.end('data: [DONE]\n\n');
  }).listen(0,'127.0.0.1');
  t.after(() => server.close());
  await once(server,'listening');
  const baseURL = 'http://127.0.0.1:'+server.address().port+'/v1';
  const {hub,home} = await isolated(t,bin,backendId === 'kimi' ? {
    KIMI_MODEL_PROVIDER_TYPE:'openai', KIMI_MODEL_NAME:'vision', KIMI_MODEL_API_KEY:'fixture',
    KIMI_MODEL_CAPABILITIES:'image_in', KIMI_MODEL_BASE_URL:baseURL,
  } : {
    OPENCODE_DISABLE_AUTOUPDATE:'true', OPENCODE_DISABLE_MODELS_FETCH:'true',
    OPENCODE_CONFIG_CONTENT: JSON.stringify({
      model:'mock/vision', enabled_providers:['mock'], command:{look:{template:'Inspect $ARGUMENTS'}},
      provider:{mock:{npm:'@ai-sdk/openai-compatible',options:{baseURL,apiKey:'fixture'},
        models:{vision:{name:'Vision',attachment:true,modalities:{input:['text','image'],output:['text']}}}}},
    }),
  });
  const key = await hub.start({backendId,target:{kind:'create',cwd:home}});
  for (let i=0;i<40 && !(await hub.capabilities(key)).commands.some(c => c.name===command);i++) await wait(50);
  const events = [], end = Promise.withResolvers();
  hub.attach(key,frame => {
    events.push(...(frame.events ?? []));
    if (frame.events?.some(event => event.type === 'turn.end')) end.resolve();
  });
  const base64 = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==';
  const images = [{mediaType:'image/png',base64}];
  if (backendId === 'kimi') {
    const rejected = await hub.submit(key,{text:'/status',clientMessageId:'no-image',images});
    assert.equal(rejected.code,'command-input');
  }
  const text = backendId === 'kimi' ? '/write-goal Inspect this' : '/look this';
  const reply = await hub.submit(key,{text,clientMessageId:'picture',images});
  assert.ok(reply.accepted,reply.reason);
  await end.promise;
  assert.equal(events.filter(e => e.type === 'turn.start').length, 1);
  assert.ok(requests.some(({messages}) => messages.some(row => row.role === 'user' &&
    JSON.stringify(row.content).includes('Inspect this') && JSON.stringify(row.content).includes(base64))), JSON.stringify(events).slice(-750));
  assert.ok(events.some(e => e.type==='assistant.message' && JSON.stringify(e).includes('image reply')),JSON.stringify(events).slice(-750));
});

test('OpenCode uses its ACP process for native HTTP session management', {
  skip:!process.env.OPENCODE_TEST_BIN, timeout:60000,
}, async t => {
  const {hub,home} = await isolated(t,process.env.OPENCODE_TEST_BIN,{
    OPENCODE_DISABLE_AUTOUPDATE:'true', OPENCODE_DISABLE_MODELS_FETCH:'true',
  });
  const key = await hub.start({backendId:'opencode',target:{kind:'create',cwd:home}});
  const id = key.split('/')[1];
  const caps = await hub.capabilities(key);
  assert.ok(caps.rename && caps.fork && caps.commands.some(x => x.name === 'pua/work'));
  const {panel} = await hub.submit(key,{text:'/pua/session',clientMessageId:'details'});
  const {ticket,schema} = await hub.panel(key,panel);
  assert.ok(schema.actions.some(a => a.id === 'choose'));
  assert.ok(schema.actions.some(a => a.id === 'share' && a.confirm));
  await hub.panel(key,{...panel,ticket,close:true});
  await hub.rename(key,'New title');
  assert.equal((await hub.sessions('opencode')).find(row => row.id === id).title,'New title');
  for (const value of [true,false]) await hub.organize('opencode',id,{action:'archived',value});
  await hub.organize('opencode',id,{action:'delete'});
  assert.ok(!(await hub.sessions('opencode')).some(row => row.id === id));
});

test('Kimi delivers native audio and stops a detached tool in its owning process', {
  skip: !process.env.KIMI_TEST_BIN, timeout: 30000,
}, async t => {
  const requests = [];
  const server = createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    requests.push(JSON.parse(body));
    const first = requests.length === 1;
    const fn = { name: 'Bash', arguments: JSON.stringify({
      command: 'echo ready && sleep 20', description: 'Test timer', run_in_background: true,
    }) };
    const answer = first ? { tool_calls: [{ index: 0, id: 'call_1', type: 'function', function: fn }] } : { content: 'ok' };
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    for (const [delta, finish_reason] of [[{role:'assistant', ...answer}, null], [{}, first ? 'tool_calls' : 'stop']])
      res.write('data: '+JSON.stringify({ id:'a',object:'chat.completion.chunk',created:1,model:'lab',
        choices:[{index:0,delta,finish_reason}] })+'\n\n');
    res.end('data: [DONE]\n\n');
  }).listen(0, '127.0.0.1');
  t.after(() => server.close());
  await once(server, 'listening');
  const { hub, home } = await isolated(t, process.env.KIMI_TEST_BIN, {
    KIMI_MODEL_PROVIDER_TYPE:'openai', KIMI_MODEL_NAME:'lab', KIMI_MODEL_API_KEY:'fixture',
    KIMI_MODEL_CAPABILITIES:'audio_in,image_in', KIMI_MODEL_BASE_URL:'http://127.0.0.1:'+server.address().port+'/v1',
  });
  const key = await hub.start({backendId:'kimi',target:{kind:'create',cwd:home}});
  const end = Promise.withResolvers();
  hub.attach(key, frame => {
    for (const e of frame.events ?? []) {
      if (e.type === 'turn.end') end.resolve();
      if (e.type === 'permission.request')
        setImmediate(() => hub.respondPermission(key, e.request.requestId, { kind:'allow-once' }));
    }
  });
  const audio = { kind:'audio', name:'a.wav', mediaType:'audio/wav', base64:'AQIDBA==' };
  await hub.submit(key, { text:'audio', clientMessageId:'audio', attachments:[audio] });
  await end.promise;
  const part = requests[0].messages.flatMap(m => m.content).find(c => c.type === 'audio_url');
  assert.equal(part.audio_url.url, 'data:audio/wav;base64,' + audio.base64);
  const { panel } = await hub.submit(key,{text:'/pua/background', clientMessageId:'list'});
  const { schema, ticket } = await hub.panel(key, panel);
  assert.ok(schema.actions.some(a => a.id === 'stop'));
  const task = schema.components[1].value;
  assert.match(task, /^main\/bash-/);
  assert.equal(await hub.stopTask(key, 'main/absent'), false);
  let page = { ticket }, output;
  for (let i=0; i<50; i++) {
    output = await hub.panel(key,{...panel,ticket:page.ticket,action:'output',values:{task}});
    page = await hub.panel(key,{...panel,ticket:output.ticket,action:'refresh',values:{}});
    if (output.schema.components[0].text.includes('ready')) break;
    await wait(100);
  }
  assert.match(output.schema.components[0].text,/ready/);
  const result = await hub.panel(key,{...panel,ticket:page.ticket,action:'stop',values:{task}});
  assert.equal(result.schema.components[0].rows[0][1], 'killed');
  assert.equal(await hub.stopTask(key, task), false);
});

test('ZCode renames and reports the native target across goal lifecycle changes', {
  skip:!process.env.ZCODE_TEST_BIN, timeout:90000,
}, async t => {
  const {randomBytes} = await import('node:crypto');
  const {hub,home} = await isolated(t,process.env.ZCODE_TEST_BIN,{
    ZCODE_CREDENTIAL_SECRET: randomBytes(32).toString('hex'), ZCODE_ACP_MODE:'guarded',
  });
  await hub.setBackendEnabled('zcode',true);
  const key = await hub.start({backendId:'zcode',target:{kind:'create',cwd:home}});
  const events = [];
  hub.attach(key,frame => events.push(...(frame.events ?? []).filter(e=>e.type==='goal.change')));
  await hub.rename(key,'Test goals');
  await hub.goal(key,'set','Reply OK');
  await hub.goal(key,'get');
  const {goal} = events.at(-1);
  assert.equal(goal.objective,'Reply OK');
  assert.equal(goal.phase,'active');
  assert.ok(goal.id);
  assert.equal(goal.budget.tokensUsed,0);
  await hub.goal(key,'pause');
  assert.equal(events.at(-1).goal.phase,'paused');
  await hub.goal(key,'resume');
  assert.equal(events.at(-1).goal.phase,'active');
  await hub.goal(key,'replace','Second');
  assert.equal(events.at(-1).goal.objective,'Second');
  await hub.goal(key,'clear');
  assert.equal(events.at(-1).operation,'clear');
});
