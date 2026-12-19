import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { DshBackend } from '../bridge/dsh-go-bridge/lib/mobile/dsh-backend.js';
import { DshEngine } from '../bridge/dsh-go-bridge/lib/mobile/dsh.js';
import { mobileCatalog } from '../bridge/dsh-go-bridge/lib/mobile/catalog.js';
import { mcpManager } from '../bridge/dsh-go-bridge/lib/mobile/mcp-manager.js';

const prefix = process.env.DSH_PREFIX;
const bridge = fileURLToPath(new URL('../bridge/dsh-go-bridge/lib/index.js', import.meta.url));

// Drive the packaged DSH agent, persistence, MCP clients and IPC. Only the
// model is a fixture. Never use a personal profile or a provider connection.
const offline = `
import {dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
process.env.HOME=dirname(fileURLToPath(import.meta.url));
process.env.DSH_HOME=process.env.HOME+'/.dsh';
process.env.DEEPSEEK_API_KEY='test-only';
const original=globalThis.fetch;
globalThis.fetch=async (input,options)=>{
  const url=new URL(input.url??input);
  if (['127.0.0.1','localhost'].includes(url.hostname)) return original(input,options);
  if (!url.pathname.endsWith('/messages')) throw new Error('offline');
  const data=JSON.parse(options.body);
  const message={id:'msg_test',role:'assistant',type:'message',model:data.model,content:[],stop_reason:null,usage:{input_tokens:40,output_tokens:0}};
  if (!data.stream) return Response.json({...message,content:[{type:'text',text:'Test title'}],stop_reason:'end_turn'});
  if (options.body.includes('wait-for-stop')) return new Promise((_,reject) =>
    options.signal.addEventListener('abort',()=>reject(options.signal.reason),{once:true}));
  if (!data.tools?.some(t => t.name === 'mcp__dsh_go_mcp__mcp_list')) throw new Error('missing MCP manager');
  const ask = options.body.includes('ask-a-question') && !options.body.includes('call_fixture');
  const frames=ask ? [
    {type:'message_start',message},
    {type:'content_block_start',index:0,content_block:{type:'tool_use',id:'call_fixture',name:'ask_user_question',input:{}}},
    {type:'content_block_delta',index:0,delta:{type:'input_json_delta',partial_json:JSON.stringify({
      questions:[{id:'color',question:'Choose a color',options:[{label:'red'},{label:'blue'}]}]
    })}},
    {type:'content_block_stop',index:0},
    {type:'message_delta',delta:{stop_reason:'tool_use',stop_sequence:null},usage:{output_tokens:4}},
    {type:'message_stop'},
  ] : [
    {type:'message_start',message},
    {type:'content_block_start',index:0,content_block:{type:'text',text:''}},
    {type:'content_block_delta',index:0,delta:{type:'text_delta',text:'hello hub'}},
    {type:'content_block_stop',index:0},
    {type:'message_delta',delta:{stop_reason:'end_turn',stop_sequence:null},usage:{output_tokens:4}},
    {type:'message_stop'}];
  return new Response(frames.map(item=>'event: '+item.type+'\\ndata: '+JSON.stringify(item)+'\\n\\n').join(''),{headers:{'content-type':'text/event-stream'}});
};
`;

test('native DSH opens, streams, cancels, previews, resumes, forks and deletes through AgentHub', {
  skip: !prefix, timeout: 90000,
}, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'hub-dsh-'));
  const preload = join(dir, 'offline.mjs'), patch = join(dir, 'bridge.patch.yml');
  await writeFile(preload, offline);
  await writeFile(patch, '- insert:\n    - id: dsh-go-bridge\n      name: ' + JSON.stringify(bridge) + '\n');
  const engine = new DshEngine(['--import='+preload, join(prefix,'node_modules/@deepseek-ai/dsh/lib/bin.js'),
    'web','--patch',patch,'--host','127.0.0.1','--port','0','--no-open']);
  const access = await mobileCatalog({dir,web:{},anchor:join(prefix,'package.json')});
  access.manager = mcpManager(access);
  const hub = new AgentHub({ dataRoot:dir, adapters:[new DshBackend(engine)], peers:[], mcpAccess:access });
  t.after(async () => {
    await hub.dispose();
    await access.shutdown();
    await rm(dir,{recursive:true,force:true});
  });
  const backends = await hub.list({only:[]});
  assert.equal(backends.find(b => b.id === 'dsh').settingsPage,'providers');
  const ids = backends.map(b => b.id);
  assert.equal(ids.filter(id => id === 'dsh').length, 1);
  assert.ok(!ids.includes('acp:dsh'));
  assert.deepEqual(hub.extensions(), {});
  const create = () => hub.start({backendId:'dsh',target:{kind:'create',cwd:dir}});
  const key = await create();
  const other = await create();
  assert.notEqual(key,other);
  assert.equal(await hub.workspaceRoot(key),dir);
  assert.equal(hub.liveSessions().filter(item => item.backendId === 'dsh').length,2);
  const received = [], first = Promise.withResolvers(), next = Promise.withResolvers(), stopped = Promise.withResolvers();
  hub.attach(key, packet => {
    for (const e of packet.events ?? []) {
      received.push(e);
      if (e.type === 'turn.start' && e.turn === 2) next.resolve({instanceId:packet.instanceId, turnToken:packet.activeTurn.turnToken});
      if (e.type === 'turn.end') (e.turn === 1 ? first : stopped).resolve(e);
    }
  });
  const send = text => hub.submit(key,{clientMessageId:randomUUID(),text});
  assert.equal((await send('hello')).accepted,true);
  assert.equal((await first.promise).reason.kind,'completed');
  assert.equal(received.filter(e => e.type === 'user.message').length,1);
  const delta = received.find(e => e.type === 'assistant.delta');
  const reply = received.find(e => e.type === 'assistant.message');
  assert.equal(delta.attemptId,reply.attemptId);
  assert.equal(reply.blocks[0].text,'hello hub');
  assert.equal(reply.usage.output,4);
  await send('wait-for-stop');
  await hub.cancel(key,'user',await next.promise);
  assert.ok(['aborted','interrupted'].includes((await stopped.promise).reason.kind));
  const answered = Promise.withResolvers();
  hub.attach(other, packet => {
    for (const event of packet.events ?? []) {
      if (event.type === 'question.request') {
        hub.answerQuestion(other,event.request.requestId,{answers:[{id:'color',selected:['blue']}]});
      }
      if (event.type === 'tool.result') answered.resolve(event);
      if (event.type === 'turn.end') answered.reject(new Error('no question'));
    }
  });
  await hub.submit(other,{clientMessageId:randomUUID(), text:'ask-a-question'});
  const result = await answered.promise;
  assert.equal(result.isError,false);
  assert.deepEqual(JSON.parse(result.text).answers,[{id:'color',selected:['blue']}]);
  assert.ok(!received.some(e => e.type === 'question.request'));
  await hub.rename(key,'test');
  await hub.close(key);
  assert.ok(engine.endpoint);
  const sessionId = key.slice(4);
  const page = await hub.preview('dsh',sessionId,{limit:12});
  assert.ok(page.events.some(e => e.type === 'assistant.message'));
  assert.ok((await hub.sessions('dsh')).some(s => s.id === sessionId));
  assert.equal(await hub.start({backendId:'dsh',target:{kind:'resume',cwd:dir,sessionId}}), key);
  await hub.close(key);
  await hub.close(other);
  assert.equal(engine.endpoint,null);
  const row = await hub.organize('dsh', sessionId, {
    action:'fork', value:'a new branch', cwd:dir,
    messages:[{role:'user',text:'hello'}, {role:'assistant',text:'hello hub'}],
  });
  const resume = () => hub.start({backendId:'dsh',target:{kind:'resume',cwd:dir,sessionId:row.id}});
  const fork = await resume();
  assert.equal(fork,'dsh/'+row.id);
  const ended = Promise.withResolvers();
  hub.attach(fork, packet => {
    for (const e of packet.events ?? []) if (e.type === 'turn.end') ended.resolve(e);
  });
  assert.equal((await hub.submit(fork,{clientMessageId:randomUUID(),text:'another prompt'})).accepted,true);
  assert.equal((await ended.promise).reason.kind,'completed');
  await hub.close(fork);
  assert.equal(await resume(),fork);
  const forkLog = hub.attach(fork,()=>{}).events;
  assert.deepEqual(forkLog.filter(e => e.type === 'user.message').map(e => e.text),['hello','another prompt']);
  assert.equal(forkLog.filter(e => e.type === 'assistant.message').length,2);
  await hub.organize('dsh',sessionId,{action:'delete'});
  assert.ok(!(await hub.sessions('dsh')).some(s => s.id === sessionId));
  assert.equal((await hub.sessions('dsh')).filter(s => s.id === row.id).length,1);
  await hub.organize('dsh',row.id,{action:'delete'});
  assert.equal(engine.endpoint,null);
});
