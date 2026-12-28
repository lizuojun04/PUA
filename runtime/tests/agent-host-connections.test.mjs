import { test } from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { Connections } from '../agent-host/lib/service/connections.js';
import { startAgentHost } from '../agent-host/lib/server.js';
import { callHost, findHost } from '../agent-host/lib/instance.js';
import { connect } from '../agent-host/lib/tui/link.js';

test('one transport per peer, lifetime follows the final view, failed opens are evicted', async () => {
  const attempts = [];
  const pool = new Connections({
    test: async (alias) => {
      if (alias === 'offline') throw Error(alias);
      const finished = Promise.withResolvers();
      attempts.push(finished);
      return { done: finished.promise, close: finished.resolve };
    },
  });
  function view() {
    const socket = new EventEmitter();
    socket.destroy = () => socket.emit('close');
    return socket;
  }
  const a = view(),
    b = view(),
    c = view();
  const request = (alias, owner) => pool.acquire({ kind: 'test', alias }, owner);
  const [left, right] = await Promise.all([request('lab', a), request('lab', b)]);
  assert.equal(left, right);
  assert.equal(attempts.length, 1);
  await request('other', c);
  a.destroy();
  assert.equal(pool.list()[0].clients, 1);
  const failed = once(b, 'close');
  attempts[0].resolve();
  await failed;
  assert.equal(pool.list()[0].alias, 'other');
  assert.notEqual(await request('lab', view()), left);
  await assert.rejects(request('offline', view()), /offline/);
  pool.close();
  assert.deepEqual(pool.list(), []);
});

async function fixture(t) {
  const dataRoot = await mkdtemp(join(tmpdir(), 'pua-host-'));
  const server = await startAgentHost({ dataRoot, gateway: { listen: { host: '127.0.0.1', discoveryPort: null } } });
  t.after(async () => {
    await server.close();
    await rm(dataRoot, { recursive: true, force: true });
  });
  return { dataRoot, gateway: server.gateway, host: await findHost(dataRoot) };
}

test('a real reload sends final progress before the terminal notification on the client socket', async t => {
  const { host } = await fixture(t);
  const link = await connect('', host);
  t.after(() => link.close());
  const received = [];
  link.notification = frame => received.push(frame.op);
  await link.call({ op: 'notifications', action: 'client', terminal: true, alias: '', ssh: true });
  const { id } = await link.call({
    op: 'custom-agent-add', agent: { label: 'Reload fixture', command: process.execPath, args: ['--version'] },
  });
  const result = await link.call({ op: 'backend-reload', backend: id }, undefined, frame => received.push(frame));
  assert.equal(result.ok, true);
  assert.equal(received[0].stage, 'finished');
  assert.equal(received[0].ok, true);
  assert.ok(received[0].durationMs >= 0);
  assert.deepEqual(received.slice(1), ['notification']);
});

test('owner actions and transport leases are unavailable to the browser and ordinary client channels', async (t) => {
  const { host } = await fixture(t);
  const url = new URL('/pua/connections', host.url);
  const headers = { cookie: 'pua-auth=' + host.token };
  assert.equal((await fetch(url, { headers })).status, 403);
  assert.equal(
    (await fetch(url, { headers: { authorization: 'Bearer ' + host.token, origin: host.url } })).status,
    403,
  );
  assert.deepEqual(await (await callHost(host, '/pua/connections')).json(), { connections: [] });
  for (const path of ['/pua/client', '/pua/relay']) {
    const ws = new WebSocket(new URL(path, host.url), { headers });
    await once(ws, 'error');
  }
  const gui = new WebSocket(new URL('/pua/v1/agent-backends/channel', host.url), { headers });
  await once(gui, 'message');
  const result = once(gui, 'message');
  gui.send(JSON.stringify({ id: 1, op: 'shell', text: 'true' }));
  assert.equal(JSON.parse((await result)[0].data).error.code, 'unknown-op');
  gui.close();
});

test(
  'GUI and terminal share a live turn, last detach does not stop work, reattach sees exactly one result',
  { timeout: 15000 },
  async (t) => {
    const { host, dataRoot } = await fixture(t);
    const script = join(dataRoot, 'agent.cjs');
    await writeFile(
      script,
      `
    if (process.argv.includes('--version')) { console.log('1.0.0'); process.exit(); }
    require('node:readline').createInterface({input:process.stdin}).on('line', line => {
      const {id,method,params} = JSON.parse(line);
      const send = data => console.log(JSON.stringify({jsonrpc:'2.0',...data}));
      const reply = result => send({id,result});
      if(method==='initialize') return reply({protocolVersion:1,agentCapabilities:{},authMethods:[]});
      if(method==='session/new') return reply({sessionId:'same-session'});
      if(method==='session/prompt') {
        const timer = setInterval(()=>{
          if (!require('node:fs').existsSync(__dirname+'/release')) return;
          clearInterval(timer);
          send({method:'session/update',params:{sessionId:params.sessionId,update:{sessionUpdate:'agent_message_chunk',content:{type:'text',text:'complete-once'}}}});
          reply({stopReason:'end_turn'});
        }, 25);
        return;
      }
      if(id!=null)reply({});
    });`,
    );
    const first = await connect('', host);
    const backend = (
      await first.call({
        op: 'custom-agent-add',
        agent: { label: 'Sync test', command: process.execPath, args: [script] },
      })
    ).id;
    const { key } = await first.call({ op: 'open', feed: true, backend, target: { kind: 'create', cwd: dataRoot } });
    assert.ok(Array.isArray((await first.call({ op: 'commands', key })).commands));
    const file = { op: 'put-file', key, name: 'example.txt' };
    const { upload } = await first.call({ ...file, data: Buffer.from('PUA ').toString('base64'), more: true });
    const { path } = await first.call({ ...file, data: Buffer.from('host').toString('base64'), upload });
    assert.equal(await readFile(path, 'utf8'), 'PUA host');
    const second = await connect('', host);
    const observed = Promise.withResolvers();
    const watching = second.call({ op: 'watch', key }, (frame) => {
      if (frame.events?.some((e) => e.type === 'user.message')) observed.resolve();
    });
    const gui = new WebSocket(new URL('/pua/v1/agent-backends/channel', host.url), {
      headers: { cookie: 'pua-auth=' + host.token },
    });
    const onInput = Promise.withResolvers();
    gui.onmessage = ({ data }) => {
      const frame = JSON.parse(data);
      if (frame.op === 'ready') gui.send(JSON.stringify({ id: 1, op: 'attach', key }));
      if (frame.id === 1) {
        assert.equal(frame.result.key, key);
        gui.send(JSON.stringify({ id: 2, op: 'submit', key, input: { clientMessageId: 'one', text: 'Wait' } }));
      }
      if (frame.events?.some((e) => e.type === 'user.message')) onInput.resolve();
    };
    await Promise.all([onInput.promise, observed.promise]);
    await second.call({ op: 'detach' });
    await watching;
    first.close();
    second.close();
    gui.close();
    await once(gui, 'close');
    await writeFile(join(dataRoot, 'release'), '');
    const resumed = await connect('', host);
    let view;
    for (let i = 0; i < 80; i++) {
      view = await resumed.call({ op: 'attach', key });
      if (view.events.some((e) => e.type === 'assistant.message')) break;
      await delay(40);
    }
    assert.equal(view.events.filter((e) => e.type === 'user.message').length, 1);
    assert.equal(view.events.filter((e) => e.type === 'assistant.message').length, 1);
    assert.match(JSON.stringify(view.events), /complete-once/);
    resumed.close();
  },
);

test(
  'paired computers share one wire for GUI, two terminal views and Hive, removal drops the routes',
  { timeout: 12000 },
  async (t) => {
    const a = await fixture(t),
      b = await fixture(t);
    const ui = await connect('', b.host);
    const invite = await ui.call({ op: 'devices', action: 'invite' });
    const { devices } = await a.gateway.join(invite.link);
    assert.equal((await ui.call({ op: 'devices' })).inviting, false);
    ui.close();
    const id = devices[0].id;
    assert.equal(devices[0].dial, true);
    assert.throws(() => b.gateway.computer(a.gateway.state().id), /unavailable/);
    const link = () => connect('@' + id, a.host);
    const [left, right] = await Promise.all([link(), link()]);
    const status = async () => (await (await callHost(a.host, '/pua/connections')).json()).connections;
    const controller = new AbortController();
    const gui = await fetch(new URL('/pua/connections', a.host.url), {
      headers: { authorization: 'Bearer ' + a.host.token },
      method: 'POST',
      signal: controller.signal,
      body: JSON.stringify({ kind: 'computer', alias: id }),
    });
    const { port, token } = JSON.parse(Buffer.from((await gui.body.getReader().read()).value));
    const target = { url: 'http://127.0.0.1:' + port, token };
    assert.equal((await callHost(target, '/')).status, 200);
    assert.equal((await status())[0].clients, 3);
    assert.equal((await left.call({ op: 'devices' })).devices[0].id, a.gateway.state().id);
    left.close();
    controller.abort();
    assert.equal((await right.call({ op: 'devices' })).devices[0].id, a.gateway.state().id);
    a.gateway.remove(id);
    for (let n = 0; n < 30 && !right.closed; n++) await delay(20);
    assert.equal(right.closed, true);
    assert.deepEqual(await status(), []);
  },
);

test('only the inviting view can cancel its pairing, disconnect withdraws the invitation', async (t) => {
  const { host, gateway } = await fixture(t);
  const owner = await connect('', host),
    other = await connect('', host);
  await owner.call({ op: 'devices', action: 'invite' });
  await other.call({ op: 'devices', action: 'cancel' });
  assert.ok(gateway.state().pairing);
  await assert.rejects(other.call({ op: 'devices', action: 'invite' }), /already|another/i);
  owner.close();
  for (let i = 0; i < 50 && gateway.state().pairing; i++) await delay(10);
  assert.ok(!gateway.state().pairing);
  other.close();
});

test('an advertised ACP compress command is visible on reattach and clears at completion', {timeout: 15000}, async t => {
  const { host, dataRoot } = await fixture(t);
  const script = join(dataRoot, 'compact.cjs');
  await writeFile(script, `
    if (process.argv.includes('--version')) { console.log('1.0.0'); process.exit(); }
    require('node:readline').createInterface({input:process.stdin}).on('line', line => {
      const {id,method} = JSON.parse(line);
      const send = data => console.log(JSON.stringify({jsonrpc:'2.0',...data}));
      const reply = result => send({id,result});
      if (method === 'initialize') return reply({protocolVersion:1,agentCapabilities:{},authMethods:[]});
      if (method === 'session/new') {
        reply({sessionId:'compact'});
        send({method:'session/update',params:{sessionId:'compact',update:{
          sessionUpdate:'available_commands_update',availableCommands:[{name:'compress',description:'Compress context'}]
        }}});
        return;
      }
      if (method === 'session/prompt') {
        const timer = setInterval(()=>{
          if (!require('node:fs').existsSync(__dirname+'/released')) return;
          clearInterval(timer);
          reply({stopReason:'end_turn'});
        }, 20);
        return;
      }
      if (id!=null) reply({});
    });
  `);
  const link = await connect('', host);
  t.after(() => link.close());
  const backend = (await link.call({op:'custom-agent-add',agent:{label:'ACP compression',command:process.execPath,args:[script]}})).id;
  const {key} = await link.call({op:'open',feed:true,backend,target:{kind:'create',cwd:dataRoot}});
  for (let i=0;i<50;i++) {
    if ((await link.call({op:'commands',key})).commands.some(c=>c.name==='compress')) break;
    await delay(20);
  }
  await link.call({op:'submit',key,input:{clientMessageId:'test-compress',text:'/compress'}});
  const snapshot = () => link.call({op:'attach',key});
  const active = await snapshot();
  assert.equal(active.activity?.kind,'compaction');
  await writeFile(join(dataRoot,'released'),'');
  let end;
  for (let i=0;i<50;i++) {
    end = await snapshot();
    if (end.activity == null) break;
    await delay(20);
  }
  assert.equal(end.activity,undefined);
  assert.equal(end.events.find(e=>e.type==='compaction.end')?.ok,true);
});
