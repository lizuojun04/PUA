import { test } from 'node:test';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { piEvents } from '../agent-host/lib/agents/harnesses/pi/events.js';

test('Pi maintains one stream for steering and starts a new turn for follow-ups', () => {
  const events = [];
  const pi = piEvents((...items) => events.push(...items));
  const user = (text, placement) => {
    pi.pending.push({text, placement, clientMessageId:text});
    pi.receive({type:'message_start', message:{role:'user',content:text,timestamp:1}});
  };
  user('original','turn');
  user('steering','steer');
  pi.receive({type:'message_start',message:{role:'assistant',timestamp:2}});
  for (const delta of ['a','b']) pi.receive({type:'message_update',
    assistantMessageEvent:{type:'text_delta',contentIndex:0,delta}});
  pi.receive({type:'message_end',message:{role:'assistant',content:'ab',timestamp:2}});
  user('later','followup');
  pi.receive({type:'agent_settled'});
  assert.deepEqual(events.filter(e => e.type === 'user.message').map(e => e.turn), [1,1,2]);
  assert.deepEqual(events.filter(e => e.type === 'assistant.delta').map(e => e.index), [0,1]);
  assert.equal(events.find(e => e.type === 'assistant.message').anchor, 'time:2');
  assert.equal(events.filter(e => e.type === 'turn.end').length, 2);
});

test('Pi RPC executes the Host MCP server and forks the chosen reply through the installed SDK',
  {skip: !process.env.PI_TEST_BIN, timeout: 45000}, async t => {
    const home = await mkdtemp(join(tmpdir(),'pua-pi-'));
    const original = process.env;
    process.env = { HOME:home, LANG:'C.UTF-8', SHELL:'/bin/sh', USER:'fixture',
      PATH:dirname(resolve(original.PI_TEST_BIN)) + ':' + original.PATH, PI_CODING_AGENT_DIR:join(home,'.pi/agent') };
    t.after(async () => {
      process.env = original;
      await rm(home,{recursive:true,force:true});
    });
    const { AgentHub } = await import('../agent-host/lib/agents/hub.js');
    let seen = false, receivedImage = false, count = 0;
    const base64 = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==';
    const server = createServer(async (req,res) => {
      let body = '';
      for await (const b of req) body += b;
      res.writeHead(200,{'content-type':'text/event-stream'});
      const first = count++ === 0;
      const call = {index:0,id:'call_lab',type:'function',function:{name:'codemode',
        arguments:JSON.stringify({code:'return await tools.mcp__pua_mcp__ping_lab({})'})}};
      seen ||= body.includes('pua-lab-success');
      receivedImage ||= body.includes('Inspect the drawing') && body.includes(base64);
      const chunk = first ? {tool_calls:[call]} : {content:'reply'};
      for (const [delta,finish_reason] of [[{role:'assistant',...chunk},null],[{},first ? 'tool_calls' : 'stop']])
        res.write('data: '+JSON.stringify({id:'a',object:'chat.completion.chunk',created:1,model:'lab',
          choices:[{index:0,delta,finish_reason}]})+'\n\n');
      res.end('data: [DONE]\n\n');
    }).listen(0,'127.0.0.1');
    await once(server,'listening');
    const agent = process.env.PI_CODING_AGENT_DIR;
    await mkdir(agent,{recursive:true});
    await writeFile(join(agent,'models.json'), JSON.stringify({providers:{local:{
      baseUrl:'http://127.0.0.1:'+server.address().port+'/v1',api:'openai-completions',
      apiKey:'fixture',models:[{id:'lab',name:'lab',input:['text','image']}]}}}));
    await writeFile(join(agent,'settings.json'),JSON.stringify({defaultProvider:'local',defaultModel:'lab'}));
    await mkdir(join(agent,'prompts'));
    await writeFile(join(agent,'prompts','look.md'),'Inspect $ARGUMENTS');
    await mkdir(join(agent,'extensions'));
    await writeFile(join(agent,'extensions','sample.js'),`
      export default function(pi) {
        pi.registerCommand('text-only', {description:'Only text', handler:async () => {}});
        pi.on('session_start', (_event, ctx) => {
          ctx.ui.setStatus('lab', 'ready');
          ctx.ui.setWidget('ref', ['old']);
          ctx.ui.setWidget('ref', ['first','second'], {placement:'belowEditor'});
          ctx.ui.setStatus('lab', undefined);
        });
      }
    `);
    const script = join(home,'svc.mjs');
    await writeFile(script,`
      import {createInterface} from 'node:readline';
      for await (const line of createInterface({input:process.stdin})) {
        const {method,id}=JSON.parse(line);
        const result = method === 'initialize'
          ? {protocolVersion:'2025-06-18',capabilities:{tools:{}},serverInfo:{name:'lab',version:'1'}}
          : method === 'tools/list' ? {tools:[{name:'ping_lab',description:'Ping',inputSchema:{type:'object'}}]}
          : method === 'tools/call' ? {content:[{type:'text',text:'pua-lab-success'}]} : {};
        if (id != null) console.log(JSON.stringify({jsonrpc:'2.0',id,result}));
      }
    `);
    const hub = new AgentHub({dataRoot:join(home,'host'),
      mcpServers:() => [{name:'pua_mcp',command:process.execPath,args:[script],env:{}}]});
    try {
      const key = await hub.start({backendId:'pi',target:{kind:'create',cwd:home}});
      const caps = await hub.capabilities(key);
      assert.equal(caps.models.current, 'local/lab');
      assert.ok(caps.steer && caps.rename);
      let done = Promise.withResolvers();
      hub.attach(key,({events=[]}) => {
        if (events.some(e => e.type === 'turn.end')) done.resolve();
      });
      await hub.rename(key,'Lab session');
      await hub.submit(key,{text:'first question',clientMessageId:'1'});
      await done.promise;
      assert.ok(seen);
      const images = [{mediaType:'image/png',base64}];
      const refused = await hub.submit(key,{text:'/text-only hi',clientMessageId:'reject',images});
      assert.equal(refused.code,'command-input');
      done = Promise.withResolvers();
      const accepted = await hub.submit(key,{text:'/look the drawing',clientMessageId:'photo',images});
      assert.ok(accepted.accepted,accepted.reason);
      await done.promise;
      assert.ok(receivedImage);
      const {panel} = await hub.submit(key,{text:'/pua/session',clientMessageId:'stats'});
      const {ticket,schema} = await hub.panel(key,panel);
      assert.ok(schema.components.some(component => component.type === 'table'));
      assert.deepEqual(schema.components.filter(c => c.label.startsWith('ref')),[
        {type:'text',label:'ref · belowEditor',text:'first\nsecond'}]);
      assert.ok(!schema.components.some(c => c.label === 'lab'));
      await hub.panel(key,{...panel,ticket,close:true});
      assert.equal((await hub.sessions('pi')).find(row => row.id === key.slice(3)).title, 'Lab session');
      const child = await hub.organize('pi',key.slice(3),{action:'fork',value:'forked'});
      assert.notEqual(child.id, key.slice(3));
      const resumed = await hub.start({backendId:'pi',target:{kind:'resume',sessionId:child.id,cwd:home}});
      const {events} = hub.attach(resumed, () => {});
      assert.equal(events.find(e => e.type === 'user.message').text, 'first question');
      assert.ok(events.some(e => e.type === 'assistant.message' && e.blocks[0]?.text === 'reply' &&
        e.anchor.startsWith('entry:')));
    } finally {
      server.close();
      await hub.dispose();
    }
  });
