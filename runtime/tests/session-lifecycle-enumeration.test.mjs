import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
const prefix=process.env.DSH_TEST_PREFIX??process.env.DSH_PREFIX;
const options={skip:!prefix&&'prepared DSH prefix required'};
async function api(){
 const load=n=>import(pathToFileURL(resolve(prefix,'node_modules/@deepseek-ai',n,'lib/index.js')));
 const [{Context},{buildSessionHeader},jsonl]=await Promise.all(['cordis','dsh-session','dsh-session-persistence-jsonl'].map(load));
 return{Context,buildSessionHeader,jsonl};
}
async function fixture(t){
 const {Context,buildSessionHeader,jsonl}=await api();
 const root=await fs.mkdtemp(join(tmpdir(),'lifecycle-enumeration-')),cwd=join(root,'workspace'),store=join(root,'sessions');
 await fs.mkdir(cwd);const contexts=[];
 t.after(async()=>{for(const ctx of contexts.reverse())await ctx.fiber.dispose();await fs.rm(root,{recursive:true,force:true})});
 async function context(){const ctx=new Context();contexts.push(ctx);await jsonl.apply(ctx,{root:store,compression:'zstd'});return ctx}
 const writer=await context(),ids=['.ordinary','.retired-valid',...Array.from({length:10},(_,i)=>`session-${i}`)];
 for(const id of ids){
  const h=await writer.sessionPersistence.create(buildSessionHeader(id,{cwd}));
  await h.append([
   {type:'turn/start',seq:0,time:1,data:{turn:1}},
   {type:'turn/end',seq:1,time:2,data:{turn:1,reason:{kind:'completed'}}},
  ]);await h.close();
 }
 await writer.fiber.dispose();contexts.splice(contexts.indexOf(writer),1);
 return{ids,context};
}
test('native deletion cannot reserve another writer and removes only the requested session after release', options, async t => {
  const f = await fixture(t), owner = await f.context(), contender = await f.context();
  const id = 'session-0', persistence = contender.sessionPersistence;
  const handle = await owner.sessionPersistence.open(id, 'write');
  try {
    await assert.rejects(persistence.reserveDeletion(id), { name: 'SessionAlreadyOwnedError' });
    assert.deepEqual((await persistence.list()).map(row => row.header.id).sort(), [...f.ids].sort());
  } finally { await handle.close(); }
  const reservation = await persistence.reserveDeletion(id);
  try { await reservation.delete(); } finally { await reservation.release(); }
  const fresh = await f.context();
  assert.deepEqual((await fresh.sessionPersistence.list()).map(row => row.header.id).sort(), f.ids.filter(v => v !== id).sort());
});
test('writer identity and artifact ownership still exclude a second real context',options,async t=>{
 const f=await fixture(t),owner=await f.context(),contender=await f.context();
 const handle=await owner.sessionPersistence.open('session-0','write');
 try{
  await assert.rejects(contender.sessionPersistence.open('session-0','write'),error=>error.name==='SessionAlreadyOwnedError');
 }finally{await handle.close()}
 const next=await contender.sessionPersistence.open('session-0','write');await next.close();
});
