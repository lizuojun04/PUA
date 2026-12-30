import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { setImmediate } from 'node:timers/promises';
import { openCodeService, panels } from '../agent-host/lib/agents/harnesses/opencode/service.js';
import { policy as opencode } from '../agent-host/lib/agents/harnesses/opencode/adapter.js';
import { policy as zcode } from '../agent-host/lib/agents/harnesses/zcode/adapter.js';

test('OpenCode authenticated stream scopes retry and summary to the correct ACP client', {timeout:3000}, async t => {
  const server = createServer((req,res) => {
    assert.equal(req.headers.authorization,'Basic test');
    assert.equal(req.url,'/event');
    res.writeHead(200, {'Content-Type':'text/event-stream'});
    const send = (type, data) => res.write('data: '+JSON.stringify({type,properties:{sessionID:'s',...data}})+'\r\n\r\n');
    send('session.status',{status:{type:'retry',attempt:2,next:5000,message:'timeout'}});
    const info = {role:'assistant',summary:true,id:'1',time:{}};
    send('message.updated',{info});
    send('message.part.updated',{part:{messageID:'1',type:'text',id:'p',text:'summary'}});
    send('message.updated',{info:{...info,time:{completed:1}}});
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const service = openCodeService('http://127.0.0.1:'+server.address().port,'Basic test');
  t.after(() => { service.close(); server.closeAllConnections(); server.close(); });
  const events = [], other = [];
  const a = opencode.acpExtension(), b = opencode.acpExtension();
  const {promise,resolve} = Promise.withResolvers();
  a.capabilities({service,sessionId:'s',emit:batch => { events.push(...batch); if (events.length===3) resolve(); }});
  b.capabilities({service,sessionId:'t',emit:batch => other.push(...batch)});
  await promise;
  a.dispose(); b.dispose();
  assert.deepEqual(other,[]);
  assert.deepEqual(events.map(e=>e.type),['notice','compaction.start','compaction.end']);
  assert.match(events[0].text,/Retry 2/);
  assert.equal(events[2].summary,'summary');
});

test('OpenCode provider login preserves actual method index and only asks applicable prompts', async () => {
  const calls = [];
  const [{panel}] = panels({providers(path,body) {
    calls.push([path,body]);
    if (path === '/provider/auth') return {test:[{type:'api'},{type:'oauth',label:'Browser',prompts:[
      {type:'select',key:'kind',message:'Kind',options:[{label:'Native',value:'n'}]},
      {type:'text',key:'skip',message:'Skip',when:{key:'kind',op:'neq',value:'n'}},
    ]}]};
    if (path.endsWith('authorize')) return {url:'https://example.org',method:'code',instructions:'Paste code'};
    return true;
  }});
  const signal = new AbortController().signal;
  let {state} = await panel.open({signal});
  for (const [action,values] of [['select',{provider:'test · Browser · 2'}],['answer',{answer:'1 · Native'}],['finish',{code:'code'}]])
    ({state}=await panel.action({action,state,values,signal}));
  assert.deepEqual(calls.slice(1),[[ '/provider/test/oauth/authorize',{method:1,inputs:{kind:'n'}}],[ '/provider/test/oauth/callback',{method:1,code:'code'}]]);
  assert.deepEqual(panels({}),[]);
});

test('ZCode account quota runs before session creation and retains provider windows and groups',async () => {
  const hub = {inspectAgent:async (id,read)=>read({agentInfo:{name:'zcode-acp-server'}}, method => {
    assert.equal(method,'account/usage_stats');
    return {glm:{kind:'success',items:[{label:'Week',leftPercent:30,nextResetTime:10}]},
      antigravity:{kind:'success',groups:[{name:'Test',buckets:[{window:'daily',usagePercent:30}]}]},
      opencode:{kind:'not_configured'}};
  })};
  assert.deepEqual(await zcode.usage(hub),[{group:'glm',window:'weekly',left:30,resetsAt:10},{group:'Test',window:'daily',left:70}]);
});

test('ZCode rereads external goal changes when an attached turn finishes, suppressing duplicate events',async () => {
  const adapter = zcode.acpExtension(), events = [];
  let goal = {objective:'review',status:'active'};
  await adapter.capabilities({sessionId:'s',init:{agentInfo:{name:'zcode-acp-server'},agentCapabilities:{_meta:{zcode:{turnState:['status']}}}},
    request:async () => ({snapshot:{session:{target:goal}}}),emit:batch => events.push(...batch)});
  for (goal of [goal,{...goal,status:'paused'},null]) {
    adapter.update({method:'status',params:{running:false}});
    await setImmediate();
  }
  adapter.dispose();
  assert.deepEqual(events.map(e=>e.goal?.phase ?? e.operation),['active','paused','clear']);
});

test('OpenCode global plugin operations preserve other entries and never return plugin options', async () => {
  const { manageConfig } = await import('../agent-host/lib/agents/harnesses/opencode/plugins.js');
  const local = 'file:///tmp/demo';
  const keep = ['@example/runtime', { mode: 'private-options' }];
  let config = { plugin: [local,keep], other:'keep' };
  const writes = [];
  async function request(patch) {
    if (patch) {
      writes.push(patch);
      config = { ...config,...patch };
    }
    return config;
  }
  assert.equal(await manageConfig(request,'list'), local+'\n@example/runtime');
  await assert.rejects(manageConfig(request,'uninstall','demo'),{code:'plugin-failed'});
  await manageConfig(request,'uninstall',local);
  assert.deepEqual(writes,[{plugin:[keep]}]);
  assert.deepEqual(config,{plugin:[keep],other:'keep'});
  await assert.rejects(manageConfig(async()=>config,'uninstall',keep[0]),/kept the plugin/);
});

test('OpenCode routes session operations to its own service and forks after the selected reply', async () => {
  const requests = [];
  const service = {
    watch() { return () => {}; },
    async call(path, body, signal, method = body ? 'POST' : 'GET') {
      requests.push({path,method,body});
      if (path.endsWith('/message')) return ['msg_a','msg_b','msg_c'].map(id => ({info:{role:'assistant',id}}));
      if (path.endsWith('/fork')) return {id:'child'};
      if (method === 'PATCH') return {id:path.split('/').pop(), ...body};
      if (method === 'DELETE') return true;
      return [];
    },
  };
  const ext = opencode.acpExtension();
  const caps = ext.capabilities({service,sessionId:'source',emit:assert.fail,init:{agentInfo:{name:'OpenCode'}}});
  await caps.rename.rename('title');
  assert.deepEqual(await caps.fork.fork('msg_b','branch'), {sessionId:'child'});
  await caps.fork.fork('msg_c');
  await assert.rejects(caps.fork.fork('gone'), /locate/);
  assert.deepEqual(requests.filter(r => r.method === 'POST').map(r => r.body), [{messageID:'msg_c'},{}]);
  assert.equal(requests[3].path, '/session/child');
  await caps.archiveSession(true);
  await caps.archiveSession(false);
  await caps.deleteSession();
  assert.equal(requests.at(-1).method, 'DELETE');
  const work = opencode.panels(caps.native,{idle:() => true}).find(p => p.name === 'pua/work');
  await work.panel.open({signal:new AbortController().signal});
  assert.deepEqual(requests.slice(-3).map(r => r.path), ['/session/source/todo','/session/source/children','/session/source/diff']);
  ext.dispose();
});

test('ZCode requires a declared native command and an acknowledgement for this session', async t => {
  const extension = zcode.acpExtension();
  t.after(() => extension.dispose());
  let commands = [], source = 'another';
  const context = {
    init:{agentInfo:{name:'zcode-acp-server'},agentCapabilities:{_meta:{zcode:{}}}},
    sessionId:'s', emit() {}, commands:() => commands, whileIdle:fn => fn(),
    async request(method, params) {
      if (method === 'session/goal') throw Object.assign(new Error('no goals'), {code:-32601});
      if (method === 'session/compact') return {__compactFailed:true};
      assert.equal(method,'session/prompt');
      assert.equal(params.prompt[0].text, '/rename updated');
      extension.update({method:'session/update', sessionId:'s', params:{sessionId:source,
        update:{sessionUpdate:'session_info_update', title:'updated'}}});
      return {stopReason:'end_turn'};
    },
  };
  const initial = await extension.capabilities(context);
  assert.equal(initial.rename, undefined);
  assert.equal(initial.compact, undefined);
  commands = [{name:'rename'},{name:'compact'}];
  const {rename, compact} = await extension.capabilities(context);
  await assert.rejects(rename.rename('updated'), /did not confirm/);
  source = 's';
  await rename.rename('updated');
  await assert.rejects(compact.run(), /compaction/);
  commands = [];
  await assert.rejects(rename.rename('updated'), /required/);
});

test('OpenCode protects native undo, redo and sharing with current session state and scoped confirmations', async () => {
  const signal = new AbortController().signal;
  let disabled = true, idle = true;
  const info = {id:'s',title:'sample',time:{updated:1}};
  const writes = [];
  const service = {
    watch:() => () => {},
    async call(path, body, _signal, method) {
      if (path === '/doc') return {paths:Object.fromEntries(['share','revert','unrevert'].map(name =>
        ['/session/{sessionID}/'+name, {post:{},delete:{}}]))};
      if (path === '/config') return { share:disabled ? 'disabled' : 'manual' };
      if (path === '/session/s') return info;
      if (path.endsWith('/message')) return ['a','b'].map(id => ({info:{id,role:'user'},parts:[{type:'text',text:'same'}]}));
      writes.push({path,body,method});
      info.time.updated++;
      if (path.endsWith('/revert')) info.revert = body;
      if (path.endsWith('/unrevert')) delete info.revert;
      if (path.endsWith('/share') && method === 'POST') info.share = {url:'https://example.org/sample'};
      if (path.endsWith('/share') && method === 'DELETE') delete info.share;
      return info;
    },
  };
  const ext = opencode.acpExtension();
  const caps = ext.capabilities({service,sessionId:'s',emit() {},whileIdle:fn=>fn()});
  const {panel} = opencode.panels(caps.native,{idle:() => idle}).find(p => p.name === 'pua/session');
  const step = (view,action,values={}) => panel.action({state:view.state,action,signal,values});
  const open = () => panel.open({signal});
  assert.ok(!(await open()).actions.some(a => a.id === 'share'));
  disabled = false;
  const first = await open();
  assert.match(first.actions.find(a => a.id === 'share').confirm,/Anyone/);
  idle = false;
  assert.ok((await step(first,'share')).closed);
  idle = true;
  info.time.updated++;
  await assert.rejects(step(first,'share'), /changed/);
  assert.equal(writes.length,0);
  const undo = await step(await open(),'choose');
  assert.match(undo.actions.find(a => a.id === 'revert').confirm,/files/);
  const [prompt] = undo.components[0].options;
  await step(undo,'revert',{prompt});
  assert.equal(info.revert.messageID,'b');
  const staged = await open();
  assert.ok(staged.actions.find(a => a.id === 'unrevert').confirm);
  await step(staged,'unrevert');
  assert.equal(info.revert,undefined);
  const link = await step(await open(),'share');
  assert.equal(link.components[0].text,info.share.url);
  await step(await open(),'unshare');
  assert.equal(info.share,undefined);
  assert.deepEqual(writes.map(w => [w.path,w.method]),[
    ['/session/s/revert','POST'],['/session/s/unrevert','POST'],
    ['/session/s/share','POST'],['/session/s/share','DELETE'],
  ]);
  ext.dispose();
});
