import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { test } from 'node:test';
import { setTimeout as wait } from 'node:timers/promises';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { acpDelegates } from '../agent-host/lib/agents/acp-delegates.js';
import { acpForms } from '../agent-host/lib/agents/acp-forms.js';
import * as vendor from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';

async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), 'pua-acp-test-'));
  t.after(() => rm(dir,{recursive:true,force:true}));
  return dir;
}

const allowed = async () => ({outcome:{outcome:'selected',optionId:'once'}});
test('ACP delegation binds file and terminal operations to one explicit approval and the correct session', async t => {
  const cwd = await fixture(t);
  const events = [], asks = [];
  const api = acpDelegates({cwd,emit:batch => events.push(...batch),authorize:async req => {
    asks.push(req);
    return asks.length === 1 ? { outcome:{ outcome:'cancelled' } } : allowed();
  }});
  t.after(() => api.close());
  const path = join(cwd,'demo.txt');
  const run = (name,params = {},signal) => api.run(name,{sessionId:'A',...params},signal);
  await assert.rejects(run('fs/write_text_file',{path,content:'rejected'}), /denied/);
  await assert.rejects(readFile(path),{code:'ENOENT'});
  await run('fs/write_text_file',{path,content:'a\nb\nc'});
  assert.deepEqual(await run('fs/read_text_file',{path,line:2,limit:1}),{content:'b'});
  const ref = await run('terminal/create',{command:process.execPath,args:['-e',"process.stdout.write('a张中!')"],outputByteLimit:5});
  await assert.rejects(run('terminal/output',{...ref,sessionId:'B'}), /Unknown terminal/);
  const status = await run('terminal/wait_for_exit',ref);
  assert.equal(status.exitCode,0);
  assert.deepEqual(await run('terminal/output',ref),{output:'中!',truncated:true,exitStatus:status});
  assert.deepEqual(events.map(e => e.type),['task.start','task.end']);
  assert.equal(asks.length,4);
  await run('terminal/release',ref);
  await assert.rejects(run('terminal/output',ref), /Unknown terminal/);
  const held = await run('terminal/create',{command:process.execPath,args:['-e','setInterval(()=>{},1000)']});
  const waiter = new AbortController();
  const exit = run('terminal/wait_for_exit',held,waiter.signal);
  waiter.abort();
  await assert.rejects(exit,{name:'AbortError'});
  assert.equal((await run('terminal/output',held)).exitStatus,undefined);
  await run('terminal/kill',held);
  assert.equal((await run('terminal/wait_for_exit',held)).signal,'SIGTERM');
  await api.close();
  await assert.rejects(run('terminal/output',held),{name:'AbortError'});
});

test('cancelling one elicitation does not cancel other requests', async () => {
  const events = [], forms = acpForms(rows => events.push(...rows));
  const abort = new AbortController();
  const req = {sessionId:'A',message:'Name?',requestedSchema:{type:'object',properties:{name:{type:'string'}}}};
  const first = forms.ask(req,abort.signal);
  const second = forms.ask(req);
  abort.abort();
  assert.equal((await first).action,'cancel');
  assert.equal(forms.size,1);
  forms.finish(events[1].request.requestId,{answers:[{id:'name',custom:'A'}]});
  assert.deepEqual(await second,{action:'accept',content:{name:'A'}});
});

test('native ACP process receives only negotiated options, publishes auth changes and cancels a single host request', {timeout:10000}, async t => {
  const cwd = await fixture(t);
  const file = join(cwd,'probe.cjs');
  await writeFile(file,`
    const fs = require('node:fs');
    const send = m => console.log(JSON.stringify({jsonrpc:'2.0',...m}));
    const cap = {auth:{status:{},logout:{}},sessionCapabilities:{options:{}}};
    const sessionId = 'acp';
    let login = true, busy;
    require('node:readline').createInterface({input:process.stdin}).on('line',line=>{
      const {method,id,params,result,error}=JSON.parse(line);
      if(method==='initialize'){
        const c=params.clientCapabilities;
        if(!c.terminal||!c.fs.readTextFile||!c.fs.writeTextFile)process.exit(1);
        return send({id,result:{protocolVersion:1,agentCapabilities:cap}});
      }
      if(method==='session/new'){
        fs.appendFileSync('calls',JSON.stringify(params)+'\\n');
        send({id,result:{sessionId:params.configOptions?'second':sessionId}});
        send({method:'session/update',params:{sessionId,update:{sessionUpdate:'session_info_update',updatedAt:'2026-01-01T00:00:00Z'}}});
        return send({method:'session/update',params:{sessionId,update:{sessionUpdate:'usage_update',used:5,size:100,cost:{amount:3,currency:'CNY'}}}});
      }
      if(method==='session/options')return send({id,result:{configOptions:[
        {id:'bool',type:'boolean',currentValue:false,name:'Review'},
        {id:'model',type:'select',name:'Model',currentValue:'a',options:[{name:'Models',options:[{value:'a',name:'A'},{value:'b',name:'B'}]}]}
      ]}});
      if(method==='auth/status')return send({id,result:{state:login?'authenticated':'unauthenticated',accounts:login?[{label:'user'}]:[]}});
      if(method==='logout'){
        login=false;
        send({method:'auth/status_update',params:{state:'unauthenticated'}});
        return send({id,result:{}});
      }
      if(method==='session/prompt'){
        busy=id;
        send({method:'fs/write_text_file',id:'w',params:{sessionId,path:process.cwd()+'/never',content:'denied'}});
        send({method:'$/cancel_request',params:{requestId:'w'}});
        return send({method:'fs/read_text_file',id:'r',params:{sessionId,path:process.cwd()+'/sample'}});
      }
      if(id==='w'&&error)fs.writeFileSync('cancelled','true');
      if(id==='r'&&result?.content==='yes')return send({id:busy,result:{stopReason:'end_turn'}});
      send({id,result:{}});
    });`);
  const hub = new AgentHub({dataRoot:cwd,load:async()=>({...vendor,ACP_PRESETS:[
    {key:'probe',label:'Demo',command:process.execPath,args:[file]}]})});
  t.after(()=>hub.dispose());
  const key = await hub.start({backendId:'probe',target:{kind:'create',cwd}});
  const events = [];
  hub.attach(key,frame=>{
    for(const event of frame.events ?? []) {
      events.push(event);
      if(event.type==='permission.request' && event.request.command.includes('/sample'))
        queueMicrotask(()=>hub.respondPermission(key,event.request.requestId,{kind:'allow-once'}));
    }
  });
  async function open(command){
    const {panel}=await hub.submit(key,{text:'/pua/'+command,clientMessageId:command});
    assert.ok(panel,command);
    const {ticket,schema}=await hub.panel(key,panel);
    return {schema,step:(action,values={})=>hub.panel(key,{...panel,ticket,action,values})};
  }
  const options=await open('session-options');
  const changes={field0:true,field1:options.schema.components[2].options[1]};
  await options.step('create',changes);
  const [original,second]=(await readFile(join(cwd,'calls'),'utf8')).trim().split('\n').map(JSON.parse);
  assert.equal('configOptions' in original,false);
  assert.deepEqual(second.configOptions,[{configId:'bool',type:'boolean',value:true},{configId:'model',value:'b'}]);
  await writeFile(join(cwd,'sample'),'yes');
  assert.equal((await hub.submit(key,{text:'files',clientMessageId:'file'})).accepted,true);
  for(let i=0;i<200&&!events.some(e=>e.type==='turn.end');i++)await wait(10);
  assert.ok(events.some(e=>e.type==='turn.end'));
  assert.equal(await readFile(join(cwd,'cancelled'),'utf8'),'true');
  await assert.rejects(readFile(join(cwd,'never')),{code:'ENOENT'});
  assert.equal(hub.pendingAsks(key).length,0);
  const account=await open('session-details');
  assert.match(JSON.stringify(account.schema),/3 CNY/);
  assert.match(JSON.stringify(account.schema),/2026-01-01/);
  assert.match(JSON.stringify(account.schema),/authenticated/);
  await account.step('logout');
  assert.ok(events.some(e=>e.type==='notice'&&e.text.includes('unauthenticated')));
  assert.deepEqual((await hub.auth(key,'status')).lines,['unauthenticated']);
});
