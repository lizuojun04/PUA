import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { PassThrough } from 'node:stream';
import { mkdtemp, mkdir, readFile, stat, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { InteractionPanels } from '../agent-host/lib/agents/interaction-panels.js';
import { resourcePanel } from '../agent-host/lib/agents/session-panels.js';
import { voice } from '../agent-host/lib/agents/harnesses/codex/voice.js';
import { outputs, references } from '../agent-host/lib/agents/harnesses/codex/references.js';
import { functionOutput } from '../agent-host/lib/agents/harnesses/codex/messages.js';
import { taskMonitor, panels } from '../agent-host/lib/agents/harnesses/kimi/tasks.js';
import { interactionPanel } from '../agent-host/lib/tui/interaction-panel.js';
import { panelVoice } from '../agent-host/lib/tui/panel-voice.js';

async function folder(t) {
  const dir = await mkdtemp(join(tmpdir(),'pua-native-'));
  t.after(() => rm(dir,{recursive:true,force:true}));
  return dir;
}
function client(t, { name, panel }) {
  const host = new InteractionPanels({ instanceId:'a', session:{ ref:{ sessionId:'s' } } });
  t.after(() => host.close());
  const target = host.open(name, panel, '');
  const call = async fields => {
    const reply = await host.request({ ...target, ...fields },panel);
    if (reply.ticket) target.ticket = reply.ticket;
    return reply;
  };
  return { host, target, call };
}

test('Voice waits for the native start, exchanges aligned PCM only and closes once', async t => {
  let event, detached = 0;
  const calls = [];
  const { call,host } = client(t,voice({ threadId:'t',
    watchRealtime(fn) { event = fn; return () => detached++; },
    async call(method,params) { calls.push([method,params]); }
  }, { idle:()=>true }));
  const data = Buffer.from([0,1,2,3]).toString('base64');
  await assert.rejects(call({ voice:data }), {code:'panel-invalid'});
  assert.ok((await call({})).schema.voice);
  await assert.rejects(call({voice:'YQ=='}), {code:'panel-invalid'});
  assert.deepEqual(await call({voice:data}), {ready:false,output:[]});
  assert.equal(host.busy,true);
  assert.deepEqual(calls.map(c=>c[0]), ['thread/realtime/start']);
  event('thread/realtime/started',{});
  event('thread/realtime/outputAudio/delta',{audio:{data,numChannels:1,sampleRate:24000}});
  assert.deepEqual(await call({voice:data}),{ready:true,output:[data]});
  assert.deepEqual(calls[1],['thread/realtime/appendAudio',{threadId:'t',audio:{
    data,sampleRate:24000,numChannels:1,samplesPerChannel:2,
  }}]);
  await call({ close:true });
  assert.equal(host.busy,false);
  assert.equal(detached,1);
  assert.equal(calls[2][0],'thread/realtime/stop');
  await assert.rejects(call({voice:data}), {code:'panel-stale'});
});

test('A rejected voice start must not terminate an existing native call',async t=>{
  const calls = [];
  const {call} = client(t,voice({threadId:'t',watchRealtime:()=>()=>{},
    async call(method){ calls.push(method); throw Error('busy'); } },{idle:()=>true}));
  await call({});
  await assert.rejects(call({voice:''}),{code:'voice-unavailable'});
  assert.deepEqual(calls,['thread/realtime/start']);
});

test('TUI opens both audio devices after explicit confirmation and server readiness, then releases both',async()=>{
  const children = [], frames = [];
  let confirmed = false;
  const ui = { async confirm() { confirmed = true; }, choose:()=>new Promise(()=>{}), notice(){}, dismiss(){} };
  const launch = (_,args) => {
    const proc = Object.assign(new EventEmitter(),{ args, stdin:new PassThrough(), stdout:new PassThrough(), kill(){ this.killed=true; } });
    children.push(proc);
    return proc;
  };
  const data = 'AQI=';
  await panelVoice(ui,async ({voice})=>{
    assert.ok(confirmed);
    frames.push(voice);
    if (frames.length === 1) return {ready:false,output:[]};
    if (frames.length === 2) return {ready:true,output:[data]};
    return {ended:'done'};
  },(cmd,args)=>{
    assert.equal(frames.length,2);
    const child = launch(cmd,args);
    if (args.includes('--record')) queueMicrotask(()=>child.stdout.write(Buffer.from(data,'base64')));
    return child;
  });
  assert.deepEqual(frames,['','',data]);
  assert.equal(children.length,2);
  assert.ok(children.every(p=>p.killed));
  assert.equal(children[1].stdin.read().toString('base64'),data);
});

test('MCP blobs retain bytes in the TUI and are saved only to a new local file',async t=>{
  const path = join(await folder(t),'sample.data');
  const {call,target} = client(t,resourcePanel(async()=>({contents:[
    {uri:'image',mimeType:'image/png',blob:'AQI='},{uri:'attachment',blob:'AP8='}
  ]})));
  await call({});
  const {schema} = await call({action:'read',values:{uri:'resources://asset',server:'files'}});
  assert.deepEqual(schema.components.map(c=>c.type),['image','file']);
  const choices = [schema.components[1],null];
  const ui = {choose:async()=>choices.shift(),prompt:async()=>path,notice(){}};
  await interactionPanel({ui,link:{call}},target);
  assert.deepEqual(await readFile(path),Buffer.from([0,255]));
  assert.equal((await stat(path)).mode & 0o777,0o600);
});

test('Mention reuse keeps the original reference and tool media is available on older pages',async t=>{
  const mention = {type:'mention',name:'calendar',path:'app://calendar'};
  let sent;
  const context = {history:()=>[{type:'user.message',blocks:[mention]}],submit:async row=>{
    sent = row; return {accepted:true};
  },older:{available:()=>true,read:async()=>({events:[functionOutput({data:{name:'test',output:[
    {type:'input_image',image_url:'data:image/png;base64,AQI='}
  ]}})]})}};
  const {call} = client(t,references(context));
  const list = await call({});
  const item = list.schema.components[0].value;
  const form = await call({action:'reuse',values:{item}});
  const values = Object.fromEntries(form.schema.components.map(f=>[f.id,f.value]));
  await call({action:'send',values:{...values,message:'hello'}});
  assert.deepEqual(sent.blocks,[mention,{type:'text',text:' hello'}]);
  const media = client(t,outputs(context));
  await media.call({});
  const earlier = await media.call({action:'older'});
  const view = await media.call({action:'view',values:{item:earlier.schema.components[0].value}});
  assert.equal(view.schema.components[0].text,'AQI=');
});

test('Kimi records are scoped by session and agent, finish once and expose native output',async t=>{
  const home = await folder(t);
  const dir = join(home,'sessions','workspace','s','agents','worker','tasks');
  const taskId = 'shell-0000abcd';
  await mkdir(join(dir,taskId),{recursive:true});
  await writeFile(join(dir,taskId,'output.log'),'进度');
  const save = status => writeFile(join(dir,taskId+'.json'),JSON.stringify({taskId,status,description:'work'}));
  await save('running');
  const events = [];
  const monitor = taskMonitor();
  t.after(()=>monitor.dispose());
  const {native} = await monitor.capabilities({env:{KIMI_CODE_HOME:home},sessionId:'s',emit:ev=>events.push(...ev)});
  await save('completed');
  const {call} = client(t,panels(native)[0]);
  await call({});
  const page = await call({action:'output',values:{task:'worker/'+taskId}});
  assert.equal(page.schema.components[0].text,'进度');
  await native.readTasks();
  assert.deepEqual(events.map(e=>e.type),['task.start','task.end']);
  assert.equal(events[1].taskId,'worker/'+taskId);
});

test('Closing during native voice startup waits for ownership and rejects a racing second microphone', async t => {
  const started = Promise.withResolvers(), calls = [];
  const command = voice({threadId:'t',watchRealtime:()=>()=>{},async call(method){
    calls.push(method);
    if (method === 'thread/realtime/start') await started.promise;
  }},{idle:()=>true});
  const {call,host} = client(t,command);
  await call({});
  const connecting = call({voice:''});
  assert.equal(host.busy,true);
  await assert.rejects(command.panel.voice(new AbortController().signal),/busy/);
  await call({close:true});
  assert.deepEqual(calls,['thread/realtime/start']);
  started.resolve();
  assert.ok((await connecting).ended);
  assert.deepEqual(calls,['thread/realtime/start','thread/realtime/stop']);
  assert.equal(host.busy,false);
});
