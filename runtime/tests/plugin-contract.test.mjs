import assert from 'node:assert/strict';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { HarnessRegistry } from '../agent-host/lib/agents/harness-registry.js';
import { createChannelGateway, probeChannel } from '../agent-host/lib/agents/gateway.js';
import { listChannelModels } from '../agent-host/lib/agents/channels.js';
import { App } from '../agent-host/lib/tui/app.js';
import { setImmediate as tick } from 'node:timers/promises';
import { directories } from '../agent-host/lib/agents/directory-plugins.js';

function fixture(t, ...plugins) {
  const root = mkdtempSync(join(tmpdir(), 'pua-ext-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const id of plugins) cpSync(new URL('../../examples/pua-plugins/' + id, import.meta.url), join(root, 'plugins', id), { recursive: true });
  return root;
}

test('version, capabilities, dependency graph, failed activation and disposal are isolated per Host', async t => {
  const root = fixture(t);
  const warnings = [];
  function install(id, dependencies = [], extra = {}) {
    const path = join(root, 'plugins', id);
    mkdirSync(path, { recursive: true });
    writeFileSync(join(path, 'plugin.json'), JSON.stringify({
      id, name: id, apiVersion: 1, dependencies, capabilities: ['harness'], harness: { entry: 'adapter.mjs' }, ...extra,
    }));
    writeFileSync(join(path, 'adapter.mjs'), [
      "import {appendFileSync} from 'node:fs';",
      "const log = ({root,pluginId}, value) => appendFileSync(root+'/events',value+pluginId+' ');",
      "export function activate(ctx) { log(ctx,'+'); if(ctx.pluginId==='bad') throw Error('private'); return ()=>log(ctx,'~'); }",
      "export function deactivate(ctx) { log(ctx,'-'); if(ctx.pluginId==='child') throw Error('private'); }",
      "export const policy = { commands(s) { if(s === 'async') return Promise.reject(Error('private')); return s === 'invalid' ? [null] : [{name:'test',execute(){throw Error('private')}}] } };",
      "export const create = ({id,name}) => ({id,descriptor:{label:name},open(){throw Error('private')}, detect(){if(name==='root') throw Error('private');return {installed:true}}});",
    ].join('\n'));
  }
  install('child',['root']); install('root'); install('bad'); install('blocked',['bad']);
  install('cycle',['loop']); install('loop',['cycle']); install('future',[],{ apiVersion: 42 });
  install('wrong',[],{ capabilities: ['provider'] }); install('absent',['missing']);
  const registry = new HarnessRegistry([]);
  await registry.load({}, { root, custom: [], report: (...args) => warnings.push(args) });
  assert.deepEqual(registry.all().map(a => a.id), ['plugin:root','plugin:child']);
  assert.equal(registry.all()[0].detect().installed, false);
  assert.equal(registry.all()[1].detect().installed, true);
  assert.throws(() => registry.all()[0].open(), {code: 'plugin-failed'});
  const policy = registry.policy('plugin:root');
  assert.deepEqual(policy.commands('invalid'), []);
  assert.deepEqual(policy.commands('async'), []);
  assert.throws(() => policy.commands()[0].execute(), {code: 'plugin-failed'});
  await registry.dispose();
  assert.equal(readFileSync(join(root,'events'), 'utf8'), '+bad -bad +root +child ~child -child ~root -root ');
  assert.doesNotMatch(JSON.stringify(warnings), /private/);
  assert.deepEqual([...directories.keys()].sort(), ['npm','registry']);
});

test('Host form validates, rotates tickets and refuses stale, forged and cross-session actions', async t => {
  const root = fixture(t, 'local-count','measure');
  const hub = new AgentHub({dataRoot: root, load: async () => ({})});
  t.after(() => hub.dispose());
  const key = await hub.start({ backendId:'plugin:local-count', target:{kind:'create',cwd:root} });
  const commands = createAgentCommands(hub);
  assert.equal((await hub.capabilities(key)).commands.find(c => c.name === 'measure').panel, 'form');
  const {panel} = await hub.submit(key, { text:'/measure 你好', clientMessageId:'form' });
  const message = {key, ...panel};
  const view = await commands.panel(message);
  assert.equal(view.schema.components[0].value,'你好');
  const send = { ...message, action:'measure', values:{ source:'你好', unit:'Bytes', trim:false } };
  await assert.rejects(commands.panel({...send, instanceId:'other'}), {code:'panel-stale'});
  await assert.rejects(commands.panel({...send, action:'evil'}), {code:'panel-invalid'});
  await assert.rejects(commands.panel({...send, values:{...send.values,unit:'unknown'}}), {code:'panel-invalid'});
  const [updated, replay] = await Promise.allSettled([commands.panel(send), commands.panel(send)]);
  assert.equal(replay.reason.code,'panel-stale');
  assert.deepEqual(updated.value.schema.components.at(-1).rows,[['Bytes','6']]);
  await assert.rejects(commands.panel(send), {code:'panel-stale'});
  assert.ok((await commands.panel({...send,ticket:updated.value.ticket,action:'done'})).closed);
  await assert.rejects(commands.panel({...send,ticket:updated.value.ticket}), {code:'panel-stale'});
  await hub.close(key);
});

test('TUI edits a panel and sends the displayed ticket and values without appending to chat', async () => {
  const frames = [], sent = [];
  const app = new App(frame => frames.push(frame));
  app.key = 'peer/session';
  app.agent = 'peer';
  app.link = {alias:'lab',call: async msg => {
    if (msg.op === 'submit') return {accepted:true,command:true,panel:{ticket:'x',instanceId:'i',command:'measure'}};
    sent.push(msg);
    if (msg.action) return {closed:true};
    return {ticket:'x',schema:{title:'Example', components:[{type:'input',id:'a',value:'',label:'Name'}],actions:[{id:'save',label:'Save'}]}};
  }};
  const done = app.input({ticket: 1, text:'/measure'});
  await tick();
  assert.equal(frames.findLast(f=>f.menu)?.menu.fullscreen,true);
  for (const args of [{index:0},{text:'test'},{index:1}]) { await app.input({id:app.ui.active.id,...args}); await tick(); }
  await done;
  assert.deepEqual(sent.at(-1),{op:'panel',key:app.key,instanceId:'i',ticket:'x',command:'measure',values:{a:'test'},action:'save'});
});

test('provider modifies exact endpoints for listing, probing, JSON and SSE without affecting another Host', async t => {
  const root = fixture(t,'relay');
  const reg = new HarnessRegistry([]);
  await reg.load({}, {root,custom:[],report:assert.fail});
  t.after(() => reg.dispose());
  const { extensions } = reg;
  const baseUrl = 'https://relay.example/v1';
  const provider = extensions.provider('openai', baseUrl);
  assert.ok(provider);
  assert.equal(new HarnessRegistry([]).extensions.provider('openai', baseUrl),undefined);
  assert.equal(extensions.provider('openai', baseUrl + '/other'),undefined);
  const calls = [];
  const fake = async (url, options) => {
    const data = options.body && JSON.parse(options.body).data;
    calls.push([String(url),options.headers['x-relay-key'],data?.model]);
    if (!data) return Response.json({available:['demo']});
    const choice = {index:0,finish_reason:'stop',[data.stream ? 'delta':'message']:{role:'assistant',content:'reply'}};
    const response = {data:{model:'demo',id:'msg',choices:[choice]}};
    return data.stream ? new Response('data: '+JSON.stringify(response)+'\n\ndata: [DONE]\n\n',
      {headers:{'content-type':'text/event-stream'}}) : Response.json(response);
  };
  const endpoints = {openai:baseUrl};
  const gw = createChannelGateway({extensions,fetchImpl:fake,resolveRoute:()=>({
    backendId:'lab',nativeProtocol:'openai',channel:{id:'test',name:'Test',endpoints,models:['demo']},token:'test',fallbacks:[],
  })});
  t.after(()=>gw.close());
  await gw.ensureStarted();
  const ep = gw.endpointFor('lab');
  const send = async stream => fetch(ep.v1Url+'/chat/completions',{method:'POST',
    headers:{authorization:'Bearer '+ep.token,'content-type':'application/json'},
    body:JSON.stringify({model:'demo',messages:[{role:'user',content:'test'}],stream})});
  for (const stream of [false,true]) {
    const reply = await send(stream);
    const text = await reply.text();
    assert.equal(reply.status,200,text);
    assert.match(text,/reply/);
  }
  const probe = await probeChannel({provider,protocol:'openai',baseUrl,apiKey:'test',fetchImpl:fake});
  assert.deepEqual(probe.models,['demo']);
  t.mock.method(globalThis,'fetch',fake);
  assert.deepEqual(await listChannelModels({endpoints,key:'test'},{extensions}),['demo']);
  assert.deepEqual(calls,[
    [baseUrl+'/predict','test','demo'],[baseUrl+'/predict','test','demo'],
    [baseUrl+'/available','test',undefined],[baseUrl+'/available','test',undefined],
  ]);
});

test('a projected MCP catalog preserves per-adapter access across restart', async t => {
  const { mobileCatalog } = await import('../agent-host/lib/managed/catalog.js');
  const dir = fixture(t);
  const access = await mobileCatalog({dir, web:{}});
  await access.refreshSources([[{
    name: 'tool', source: 'native', settings: {transport:'stdio',command:'example'},
    revision:'native-1', available:true, excludedAgents:['plugin:example'],
  }]]);
  await access.shutdown();
  const next = await mobileCatalog({dir, web:{}});
  t.after(() => next.shutdown());
  const {servers} = await next.list();
  assert.deepEqual(servers.find(s => s.name === 'tool').excludedAgents, ['plugin:example']);
});

test('a rejecting codec cannot poison another endpoint or leave an unhandled promise', async t => {
  const root = fixture(t, 'relay');
  const bad = join(root, 'plugins', 'broken');
  mkdirSync(bad);
  writeFileSync(join(bad, 'plugin.json'), JSON.stringify({
    apiVersion: 1, id: 'broken', name: 'Broken', capabilities:['provider'], entry:'plugin.mjs',
    provider:{protocol:'openai',baseUrl:'https://broken.example/v1'},
  }));
  writeFileSync(join(bad, 'plugin.mjs'),
    "export const provider = { async headers() { throw Error('private'); }, createUpstreamStreamDecoder() { return { push() { throw Error('private'); } }; } };");
  const reg = new HarnessRegistry([]);
  t.after(() => reg.dispose());
  const warnings = [];
  await reg.load({}, {root, custom:[], report: (...args) => warnings.push(args)});
  const broken = reg.extensions.provider('openai','https://broken.example/v1');
  assert.throws(() => broken.headers({}), {code:'plugin-failed'});
  assert.throws(() => broken.createUpstreamStreamDecoder().push({}), {code:'plugin-failed'});
  await tick();
  assert.doesNotMatch(JSON.stringify(warnings), /private/);
  assert.equal(reg.extensions.provider('openai','https://relay.example/v1/').modelsUrl('ok'), 'ok/available');
});
