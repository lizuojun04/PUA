import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';

for (const root of ['bridge/pua-bridge','agent-host']) {
  const { AgentHub } = await import('../'+root+'/lib/agents/hub.js');
  const { createAgentCommands } = await import('../'+root+'/lib/agents/commands.js');
  const setup = async (t, options = {}) => {
    const dir = await mkdtemp(join(tmpdir(),'pua-library-'));
    const sent = [];
    function adapter(id) {
      const db = new Map(), titles = new Map(), archived = new Map();
      return {
        id, descriptor:{label:id}, bundled:true,
        catalog: {
          list: async () => [...db.keys()].map(id=>({id,cwd:dir,title:{text:titles.get(id) ?? 'saved'},archived:archived.get(id) ?? false})),
          rename: async (id,title)=>titles.set(id,title),
          archive: async (id,value)=>archived.set(id,value),
          delete: async id=>db.delete(id),
          preview: async id=>({events:db.get(id),hasEarlier:false}),
        },
        async open(target) {
          const sessionId = target.kind === 'resume' ? target.sessionId : randomUUID();
          if (!db.has(sessionId)) db.set(sessionId,[]);
          const log = db.get(sessionId);
          let emit;
          return {
            ref:{backendId:id,sessionId}, cwd:dir,status:'idle',capabilities:{images:{},fork:{fork:async (anchor,title)=>{
              const offset = log.findIndex(e=>e.anchor===anchor);
              assert.notEqual(offset,-1);
              const child = randomUUID();
              db.set(child, log.slice(0,offset+2));
              titles.set(child,title);
              return {sessionId:child};
            }} },
            history:async ()=>[...log], subscribe(f) { emit=f;return ()=>{}; },
            async submit({text,clientMessageId,images}) {
              sent.push({id,text,images});
              const events = [
                {type:'user.message',id:clientMessageId,text,images},
                {type:'turn.start',turn:1},
                {type:'assistant.message',attemptId:randomUUID(),anchor:randomUUID(),blocks:[{type:'text',text:'advice'}]},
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
    assert.equal(hub.liveSessions().find(s=>s.key===key),undefined);
    const next = await restart();
    const [row] = await next.sessions('one');
    assert.equal(row.title,'Custom');
    assert.ok(row.pinned && row.archived);
    await edit('archived',false);
    await edit('delete');
    assert.deepEqual(await next.sessions('one'),[]);
    await assert.rejects(next.start({backendId:'one',target:{kind:'resume',sessionId:id}}),{code:'session-deleted'});
  });

  test(root+' restores fork image references after detach, never persists bytes and preserves missing slots',async t=>{
    const {hub,key,id,edit,dir,adapters,restart,sent}=await setup(t);
    const png='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    const images=[0,3].map((offset,i)=>({base64:png,mediaType:'image/png',mark:[offset,i+1]}));
    await hub.submit(key,{clientMessageId:'first',text:'前后',images});
    const raw=(await adapters[0].catalog.preview(id)).events[0];
    raw.images[0].read=async()=>{throw Object.assign(Error('gone'),{code:'ENOENT'});};
    raw.images[1].read=async()=>Buffer.from(png,'base64');
    const through=hub.attach(key,()=>{}).events.find(e=>e.type==='assistant.message').attemptId;
    await hub.submit(key,{clientMessageId:'last',text:'excluded'});
    await assert.rejects(edit('fork','bad',{through:'first'}),{code:'reply-unavailable'});
    await hub.close(key);
    const row=await edit('fork','images',{through,messages:[{role:'user',text:'forged'}]});
    const stored=await readFile(join(dir,'conversations','index.json'),'utf8');
    assert.ok(!stored.includes(png) && !stored.includes('forged') && !stored.includes('excluded'));
    const next=await restart();
    const preview=await next.preview('one',row.id);
    const saved=preview.events.find(e=>e.type==='user.message');
    assert.equal((await (await next.image('one/'+row.id,saved.images[1].id)).read()).toString('base64'),png);
    const branch=await next.start({backendId:'one',target:{kind:'resume',sessionId:row.id,cwd:dir}});
    const history=next.attach(branch,()=>{}).events;
    const user=history.find(e=>e.type==='user.message');
    assert.deepEqual(user.imageMarks,[[0,1],[3,2]]);
    assert.equal((await (await next.image(branch,user.images[1].id)).read()).toString('base64'),png);
    await next.submit(branch,{clientMessageId:'another',text:'continue'});
    assert.equal(sent.at(-1).text,'continue');
    assert.equal(sent.at(-1).images?.length ?? 0,0);
    await assert.rejects((await next.image(branch,user.images[0].id)).read(),/gone/);
    assert.deepEqual(next.attach(branch,()=>{}).events.filter(e=>e.type==='user.message').map(e=>[e.text,e.images?.length ?? 0]),[['前后',2],['continue',0]]);
  });

  test(root+' forks the native dialogue without injecting history into the next prompt',async t=>{
    const {hub,key,edit,restart,dir,sent}=await setup(t);
    await hub.submit(key,{clientMessageId:randomUUID(),text:'question'});
    const row=await edit('fork','branch');
    const target = {kind:'resume',sessionId:row.id,cwd:dir};
    assert.equal((await hub.preview('one',row.id)).events[0].text,'question');
    const branch = await hub.start({backendId:'one',target});
    assert.notEqual(branch,key);
    const received=[];
    hub.attach(branch,p=>received.push(...p.events??[]));
    await hub.submit(branch,{clientMessageId:randomUUID(),text:'continue'});
    assert.equal(sent[1].text,'continue');
    assert.equal(received.find(e=>e.type==='user.message').text,'continue');
    assert.equal(hub.attach(key,()=>{}).events.filter(e=>e.type==='user.message').length,1);
    const next=await restart();
    assert.equal((await next.sessions('one')).length,2);
    assert.equal(await next.start({backendId:'one',target}),branch);
    const history=next.attach(branch,()=>{}).events;
    assert.deepEqual(history.filter(e=>e.type==='user.message').map(e=>e.text),['question','continue']);
    await next.submit(branch,{clientMessageId:randomUUID(),text:'next'});
    assert.equal(sent[2].text,'next');
    await next.organize('one',row.id,{action:'delete'});
    assert.equal((await next.sessions('one')).length,1);
  });
}
