import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import * as vendor from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';
import { resolveDshArgs } from '../agent-host/lib/agents/harnesses/dsh/channel.js';

async function isolated(t) {
  const root = await mkdtemp(join(tmpdir(), 'pua-transport-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  return root;
}

function attach(hub, key) {
  const events = [], end = Promise.withResolvers();
  const seed = hub.attach(key, frame => {
    events.push(...frame.events ?? []);
    if (frame.events?.some(e => e.type === 'turn.end')) end.resolve();
  });
  return { events, seed: seed.events, finished: end.promise };
}
const input = text => ({ text, clientMessageId: randomUUID() });

test('overlapping Antigravity prompts stay in one turn and fork carries the chosen reply id', { timeout: 15000 }, async t => {
  const cwd = await isolated(t);
  const agent = join(cwd, 'test.mjs');
  await writeFile(agent, `
    import { createInterface } from 'node:readline';
    import assert from 'node:assert/strict';
    let first;
    const write = data => console.log(JSON.stringify({jsonrpc:'2.0',...data}));
    for await (const line of createInterface({input: process.stdin})) {
      const {id,method,params} = JSON.parse(line);
      if(method==='initialize') write({id,result:{protocolVersion:1,agentInfo:{name:'Antigravity ACP Server',version:'1.6.6'},agentCapabilities:{sessionCapabilities:{fork:{},close:{}}}}});
      else if(method==='session/new') write({id,result:{sessionId:'test'}});
      else if(method==='session/prompt') {
        if (!first) { first=id; continue; }
        assert.equal(params.prompt[0].text, 'steer');
        write({id:first,result:{stopReason:'end_turn'}});
        write({method:'session/update',params:{sessionId:'test',update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:'ok'},messageId:'step-3'}}});
        write({id,result:{stopReason:'end_turn'}});
      } else if(method==='session/fork') {
        assert.deepEqual(params._meta.jetbrains.air.fork,{version:1,messageId:'step-3'});
        write({id,result:{sessionId:'new'}});
      } else write({id,result:{}});
    }
  `);
  const hub = new AgentHub({ dataRoot: cwd, load: async () => ({ ...vendor,
    ACP_PRESETS: [{ key: 'agy', label: 'Antigravity', command: process.execPath, args: [agent] }] }) });
  t.after(() => hub.dispose());
  const key = await hub.start({ backendId: 'agy', target: { kind: 'create', cwd } });
  const { events, finished } = attach(hub, key);
  assert.equal((await hub.capabilities(key)).steer, true);
  await hub.submit(key, input('first'));
  await hub.submit(key, input('steer'), 'steer');
  await finished;
  assert.equal(events.filter(e => e.type === 'turn.end').length, 1);
  assert.equal(events.filter(e => e.type === 'turn.start').length, 1);
  assert.deepEqual(events.filter(e => e.type === 'user.message').map(e => e.text), ['first', 'steer']);
  const through = events.find(e => e.type === 'assistant.message').attemptId;
  assert.equal((await hub.organize('agy', 'test', { action: 'fork', value: 'test branch', through })).id, 'new');
});

test('DSH ACP and its in-process Cordis controller share one writable session', {
  skip: !process.env.DSH_PREFIX, timeout: 45000,
}, async t => {
  const cwd = await isolated(t);
  const gate = Promise.withResolvers(), release = Promise.withResolvers();
  let steered = false, attached = false;
  const model = createServer(async (req, res) => {
    let data = '';
    for await (const part of req) data += part;
    if (data.includes('cancel-file-turn')) return;
    gate.resolve();
    await release.promise;
    attached ||= data.includes('native-file.txt');
    steered ||= data.includes('second instruction');
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    for (const [delta, finish_reason] of [[{ role: 'assistant', content: 'reply' }, null], [{}, 'stop']])
      res.write('data: ' + JSON.stringify({ id:'a', object:'chat.completion.chunk', created:1, model:'lab',
        choices: [{ index:0, delta, finish_reason }] }) + '\n\n');
    res.end('data: [DONE]\n\n');
  });
  model.listen(0, '127.0.0.1');
  await once(model, 'listening');
  t.after(() => { release.resolve(); model.close(); });
  const args = resolveDshArgs(['--profile', 'acp'], cwd, { name: 'Local', models: ['lab'],
    endpoints: { openai: 'http://127.0.0.1:' + model.address().port + '/v1' } });
  const load = async () => ({ ...vendor, ACP_PRESETS: [{
    key: 'dsh', label: 'DSH', command: join(process.env.DSH_PREFIX, 'node_modules/.bin/dsh'), args,
    env: { HOME: cwd, DSH_HOME: join(cwd,'.dsh'), PUA_DSH_API_KEY: 'test-only' },
  }] });
  const createHub = (dataRoot) => {
    const host = new AgentHub({ dataRoot, load });
    t.after(() => host.dispose());
    return host;
  };
  const hub = createHub(cwd);
  const key = await hub.start({ backendId: 'dsh', target: { kind: 'create', cwd } });
  const { events, finished } = attach(hub,key);
  await hub.rename(key,'Source');
  assert.equal((await hub.capabilities(key)).embeddedContext, true);
  await hub.submit(key, {...input('first instruction'),attachments:[
    {kind:'file',name:'native-file.txt',mediaType:'text/plain',base64:Buffer.from('hello').toString('base64')},
  ]});
  await gate.promise;
  await assert.rejects(hub.organize('dsh', key.slice(4), { action: 'delete' }), { code: 'session-active' });
  const result = await hub.submit(key, input('second instruction'), 'steer');
  assert.equal(result.accepted, true);
  release.resolve();
  await finished;
  assert.ok(steered && attached);
  assert.equal(events.filter(e => e.type === 'turn.start').length, 1);
  const child = await hub.organize('dsh', key.slice(4), { action:'fork', value:'Only this turn' });
  const next = await hub.start({ backendId: 'dsh', target: { kind:'resume', cwd, sessionId:child.id } });
  const { seed } = attach(hub, next);
  assert.equal(seed.findLast(e => e.type === 'session.title').title, 'Only this turn');
  assert.ok(seed.some(e => e.type === 'assistant.message' && e.blocks[0].text === 'reply'));
  for (const [action, phase] of [['set','active'],['pause','paused'],['replace','paused'],['resume','active'],['clear',undefined]]) {
    await hub.goal(key, action, ['set','replace'].includes(action) ? 'Objective ' + action : undefined);
    assert.equal(events.findLast(e => e.type === 'goal.change')?.goal?.phase, phase);
  }
  const cancel = attach(hub, key);
  await hub.submit(key, {...input('cancel-file-turn'),attachments:[
    {kind:'file',name:'cancel.txt',mediaType:'text/plain',base64:'ZmlsZQ=='},
  ]});
  const { instanceId, activeTurn } = hub.attach(key, () => {});
  await hub.cancel(key,'user',{ instanceId, turnToken:activeTurn.turnToken });
  await cancel.finished;
  assert.equal(cancel.events.findLast(e => e.type === 'turn.end').reason.kind, 'interrupted');
  await hub.rename(key,'Recovered');
  const remove = id => hub.organize('dsh', id, { action: 'delete' });
  const source = key.slice(4);
  const other = createHub(join(cwd, 'other'));
  await other.list({ only: ['dsh'] });
  assert.ok((await other.sessions('dsh')).some(row => row.id === source));
  await assert.rejects(other.organize('dsh', source, { action: 'delete' }), { code: 'writer-held' });
  assert.ok((await other.sessions('dsh')).some(row => row.id === source));
  assert.equal((await remove(source)).deleted, true);
  await hub.close(next);
  const rows = await hub.sessions('dsh');
  assert.ok(!rows.some(row => row.id === source));
  assert.ok(rows.find(row => row.id === child.id)?.actions.includes('delete'));
  assert.equal((await remove(child.id)).deleted, true);
  await assert.rejects(remove(child.id), { code: 'session-deleted' });
  await assert.rejects(remove(randomUUID()), { code: 'not-found' });
  const fresh = createHub(join(cwd, 'fresh'));
  await fresh.list({ only: ['dsh'] });
  assert.deepEqual(await fresh.sessions('dsh'), []);
});
