import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout as wait } from 'node:timers/promises';
import { codexBackend, closeAllCodexHubs, useClaudeSdkModule, claudeBackend } from '../agent-host/lib/vendor/agent-backends/agent-backends.mjs';
import { policy as codex } from '../agent-host/lib/agents/harnesses/codex/adapter.js';
import { policy as claude } from '../agent-host/lib/agents/harnesses/claude/adapter.js';
import { CommandRegistry } from '../agent-host/lib/agents/command-registry.js';

const image = { mediaType: 'image/png', bytes: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==','base64') };
const images = [{ id: 'i', mediaType: image.mediaType, read: async () => image.bytes }];

async function fixture(t, handle) {
  const cwd = await mkdtemp(join(tmpdir(), 'pua-native-'));
  const server = createServer(handle).listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.close();
    await rm(cwd, { recursive: true, force: true });
  });
  const env = { HOME: cwd, PATH: process.env.PATH, NO_PROXY: 'localhost,127.0.0.1' };
  return { cwd, env, base: 'http://127.0.0.1:' + server.address().port };
}

function registryFor(session, policy) {
  return new CommandRegistry({ session, instanceId: 'native', activity: {}, queue: [] }, policy, () => {});
}

test('Codex temporary side thread retains parent context and keeps both answers off the main transcript', {
  skip: !process.env.PUA_TEST_CODEX_BIN, timeout: 30000,
}, async t => {
  const requests = [];
  const { cwd, env, base } = await fixture(t, async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    if (!req.url.endsWith('/responses')) return res.writeHead(404).end();
    requests.push(body);
    res.writeHead(200, {'content-type':'text/event-stream'});
    const id = 'answer' + requests.length;
    const item = { role:'assistant', type:'message', id, content:[{type:'output_text',text:id}] };
    for (const e of [{type:'response.created',response:{id}}, {type:'response.output_item.done',item},
      {type:'response.completed',response:{id,status:'completed',output:[item]}}])
      res.write('event: '+e.type+'\ndata: '+JSON.stringify(e)+'\n\n');
    res.end();
  });
  env.CODEX_HOME = env.CODEX_SQLITE_HOME = cwd;
  await writeFile(join(cwd, 'config.toml'), `model="gpt-5.4"
model_provider="local-test"
[model_providers.local-test]
name="test"
base_url="${base}/v1"
wire_api="responses"
`);
  const session = await codexBackend.open({kind:'create',cwd},
    {cwd,env,executableOverride:process.env.PUA_TEST_CODEX_BIN,locale:()=> 'en',debug(){}},{env});
  const api = session.capabilities.native;
  const registry = registryFor(session, codex);
  try {
    await api.call('thread/inject_items',{threadId:api.threadId,items:[
      {type:'message',role:'user',content:[{type:'input_text',text:'PARENT'}]},
    ]});
    const {panel} = await registry.dispatch({text:'/btw FIRST', images:[{}]}, [image]);
    async function poll(view) {
      for (let i=0; i<100 && view.schema.actions.some(a=>a.id==='refresh'); i++) {
        await wait(50);
        view = await registry.panel({...panel,ticket:view.ticket,action:'refresh',values:{}});
      }
      return view;
    }
    const one = await poll(await registry.panel(panel));
    assert.match(requests[0], /Side conversation boundary\./);
    assert.match(requests[0], /PARENT/);
    assert.match(requests[0], /data:image\/png;base64,/);
    assert.ok(one.schema.components.some(c => c.text === 'answer1'));
    const two = await poll(await registry.panel({...panel,ticket:one.ticket,action:'ask',values:{prompt:'SECOND'}}));
    assert.match(requests[1], /FIRST/);
    assert.match(requests[1], /SECOND/);
    assert.ok(two.schema.components.some(c => c.text === 'answer2'));
    await registry.panel({...panel,ticket:two.ticket,close:true});
    const result = await api.call('thread/read',{threadId:api.threadId,includeTurns:true});
    assert.doesNotMatch(JSON.stringify(result.thread.turns), /FIRST|SECOND|answer1|answer2/);
    for (const text of ['/diff', '/review', '/usage', '/plan off']) {
      const receipt = await session.submit({ clientMessageId: crypto.randomUUID(), text, images }, 'turn');
      assert.equal(receipt.accepted, false, text);
      assert.match(receipt.reason, /does not accept images/);
    }
    for (const text of ['/plan', '/plan 按图设计']) {
      const count = requests.length;
      const receipt = await session.submit({ clientMessageId: crypto.randomUUID(), text, images }, 'turn');
      assert.equal(receipt.accepted, true);
      for (let i = 0; i < 150 && (requests.length === count || session.status !== 'idle'); ++i) await wait(40);
      assert.equal(requests.length, count + 1);
      assert.match(requests.at(-1), /data:image\/png;base64,/);
    }
  } finally {
    registry.close();
    await session.dispose();
    await closeAllCodexHubs();
  }
});

test('Claude CLI and SDK process goal, focus, diagnosis, color and reload in an isolated session', {
  skip: !process.env.PUA_TEST_CLAUDE_SDK, timeout: 30000,
}, async t => {
  const calls = [];
  const prompts = [];
  const { cwd, env, base } = await fixture(t, async (req,res) => {
    calls.push(req.url.split('?')[0]);
    let body = '';
    for await (const chunk of req) body += chunk;
    if (req.url.startsWith('/v1/messages?') || req.url === '/v1/messages') prompts.push(JSON.parse(body).messages);
    res.writeHead(400).end();
  });
  const sdk = pathToFileURL(process.env.PUA_TEST_CLAUDE_SDK);
  useClaudeSdkModule(sdk.href);
  const executableOverride = new URL('../claude-agent-sdk-linux-x64/claude',sdk).pathname;
  Object.assign(env,{CLAUDE_CONFIG_DIR:cwd, ANTHROPIC_API_KEY:'fixture', ANTHROPIC_BASE_URL:base,
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC:'1'});
  const session = await claudeBackend.open({kind:'create',cwd},{cwd,env,executableOverride,locale:()=> 'en',debug(){}});
  const registry = registryFor(session,claude);
  try {
    const {goals, commands} = session.capabilities;
    assert.deepEqual(Object.keys(goals),['get','set','replace','clear']);
    const turn = async perform => {
      const end = Promise.withResolvers();
      const events = [];
      const off = session.subscribe(batch => {
        events.push(...batch);
        if (batch.some(e=>e.type==='turn.end')) end.resolve();
      });
      try {
        await perform();
        await end.promise;
        return JSON.stringify(events);
      } finally { off(); }
    };
    const focus = await registry.dispatch({text:'/focus on'});
    assert.match((await registry.panel(focus.panel)).notice,/on/);
    assert.match(await turn(goals.get), /No goal set/);
    assert.match(await turn(goals.clear), /No goal set/);
    const names = (await commands.list()).map(c=>c.name);
    for (const name of ['color','reload-plugins','doctor']) assert.ok(names.includes(name));
    for (const [text, expected] of [['/color blue',/color set to: blue/],['/reload-plugins', /Reloaded/]])
      assert.match(await turn(()=>session.submit({text,clientMessageId:crypto.randomUUID()}, 'turn')),expected);
    const {panel} = await registry.dispatch({text:'/pua/diagnostics'});
    const page = await registry.panel(panel);
    const report = await registry.panel({...panel,ticket:page.ticket,action:'run',values:{}});
    assert.match(report.schema.components[0].text, /Claude Code doctor/);
    assert.ok(!calls.includes('/v1/messages'));
    const change = async perform => {
      const result = JSON.parse(await turn(perform)).find(e=>e.nativeType==='claude/active_goal');
      return claude.events[result.nativeType](result);
    };
    const first = await change(() => goals.set('Finish the review'));
    assert.equal(first.goal.objective, 'Finish the review');
    assert.deepEqual(await change(goals.get), first);
    const next = await change(() => goals.replace('Check the build'));
    assert.equal(next.goal.objective, 'Check the build');
    assert.deepEqual(await change(goals.get), next);
    assert.equal((await change(goals.clear)).operation,'clear');
    assert.equal((await change(goals.get)).operation,'clear');
    const attached = async text => {
      const input = { text, images, clientMessageId: crypto.randomUUID() };
      assert.equal(await registry.dispatch(input, [image]), undefined);
      return session.submit(input, 'turn');
    };
    assert.match(await turn(() => attached('/goal Look at picture')), /Goal set: Look at picture/);
    assert.equal((await change(goals.get)).goal.objective, 'Look at picture');
    assert.ok(prompts.some(messages => messages.some(m => Array.isArray(m.content) &&
      m.content.some(c => c.type === 'image') && m.content.some(c => c.text?.includes('<command-name>/goal</command-name>')))));
  } finally {
    registry.close();
    await session.dispose();
  }
});
