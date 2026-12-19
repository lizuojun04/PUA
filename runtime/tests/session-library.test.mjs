import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';

for (const root of ['bridge/dsh-go-bridge','agent-host']) {
  const { AgentHub } = await import('../'+root+'/lib/agents/hub.js');
  const { createAgentCommands } = await import('../'+root+'/lib/agents/commands.js');
  const setup = async (t, options = {}) => {
    const dir = await mkdtemp(join(tmpdir(),'pua-library-'));
    const sent = [];
    function adapter(id) {
      const db = new Map();
      return {
        id, descriptor:{label:id}, bundled:true,
        catalog: {
          list: async () => [...db.keys()].map(id=>({id,cwd:dir,title:{text:'saved'}})),
          preview: async id=>({events:db.get(id),hasEarlier:false}),
        },
        async open(target) {
          const sessionId = target.kind === 'resume' ? target.sessionId : randomUUID();
          if (!db.has(sessionId)) db.set(sessionId,[]);
          const log = db.get(sessionId);
          let emit;
          return {
            ref:{backendId:id,sessionId}, cwd:dir,status:'idle',capabilities:{},
            history:async ()=>[...log], subscribe(f) { emit=f;return ()=>{}; },
            async submit({text,clientMessageId}) {
              sent.push({id,text});
              const events = [
                {type:'user.message',id:clientMessageId,text},
                {type:'turn.start',turn:1},
                {type:'assistant.message',attemptId:randomUUID(),blocks:[{type:'text',text:'advice'}]},
                {type:'turn.end',turn:1,reason:{kind:'completed'}},
              ];
              log.push(...events);
              emit(events);
              return {accepted:true};
            },
            async dispose(){},
          };
        },
      };
    }
    const adapters = [adapter('one'),adapter('two')];
    const make = () => new AgentHub({dataRoot:dir,adapters,load:async()=>({}),...options});
    let hub = make();
    t.after(async()=>{await hub.dispose();await rm(dir,{recursive:true,force:true});});
    const key = await hub.start({backendId:'one',target:{kind:'create',cwd:dir}});
    const id = key.slice(4);
    const edit = (action,value,extra={})=>createAgentCommands(hub).organize({backend:'one',sessionId:id,action,value,cwd:dir,...extra});
    return {hub,key,id,dir,sent,edit,adapters,restart:async()=>{await hub.dispose();return hub=make();}};
  };

  test(root+' manages titles, pinned and archived rows without the vendor module', async t=>{
    const {hub,key,edit,restart,id}=await setup(t);
    await Promise.all([edit('rename','Custom'),edit('pinned',true),edit('archived',true)]);
    assert.equal(hub.liveSessions().find(s=>s.key===key).title,'Custom');
    const next = await restart();
    const [row] = await next.sessions('one');
    assert.equal(row.title,'Custom');
    assert.ok(row.pinned && row.archived);
    await edit('archived',false);
    await edit('delete');
    assert.deepEqual(await next.sessions('one'),[]);
    await assert.rejects(next.start({backendId:'one',target:{kind:'resume',sessionId:id}}),{code:'session-deleted'});
  });

  const messages = [{role:'user',text:'question'},{role:'assistant',text:'selected answer'}];
  test(root+' forks a durable dialogue and injects it once without polluting the original',async t=>{
    const {hub,key,edit,restart,dir,sent}=await setup(t);
    const row=await edit('fork','branch',{messages});
    const target = {kind:'resume',sessionId:row.id,cwd:dir};
    assert.equal((await hub.preview('one',row.id)).events[0].text,'question');
    const branch = await hub.start({backendId:'one',target});
    assert.notEqual(branch,key);
    const received=[];
    hub.attach(branch,p=>received.push(...p.events??[]));
    await hub.submit(branch,{clientMessageId:randomUUID(),text:'continue'});
    assert.ok(sent[0].text.includes('selected answer'));
    assert.equal(received.find(e=>e.type==='user.message').text,'continue');
    assert.equal(hub.attach(key,()=>{}).events.filter(e=>e.type==='user.message').length,0);
    const next=await restart();
    assert.equal((await next.sessions('one')).length,2);
    assert.equal(await next.start({backendId:'one',target}),branch);
    const history=next.attach(branch,()=>{}).events;
    assert.deepEqual(history.filter(e=>e.type==='user.message').map(e=>e.text),['question','continue']);
    await next.submit(branch,{clientMessageId:randomUUID(),text:'next'});
    assert.equal(sent[1].text,'next');
    await next.organize('one',row.id,{action:'delete'});
    assert.equal((await next.sessions('one')).length,1);
  });
  test(root+' checks the source grant before opening a reviewer', async t=>{
    const {hub,key,sent}=await setup(t,{peers:[],mcpAccess:{
      restrictPeers:true, lend:async()=>({servers:[],permits:async()=>false}),close() {},
    }});
    await assert.rejects(createAgentCommands(hub).review({key,backend:'two',messages}),{code:'mcp-denied'});
    assert.equal(sent.length,0);
    assert.equal(hub.liveSessions().length,1);
  });
  test(root+' routes the selected passage to the reviewer and returns its opinion to the original',async t=>{
    const {hub,key,id,sent}=await setup(t);
    const c=createAgentCommands(hub);
    await c.review({key,backend:'two',messages,focus:'scope'});
    assert.deepEqual(sent.map(a=>a.id),['two']);
    assert.match(sent[0].text,/selected answer/);
    assert.match(sent[0].text,/scope/);
    assert.equal(hub.liveSessions().length,1);
    assert.match(hub.attach(key,()=>{}).events.at(-1).blocks[0].text,/advice/);
    assert.match((await hub.preview('one',id)).events.at(-1).blocks[0].text,/advice/);
    await assert.rejects(c.review({key,backend:'one',messages}),{code:'bad-request'});
  });
}
