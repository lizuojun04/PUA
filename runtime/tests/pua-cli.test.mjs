import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { appendFile, cp, mkdtemp, mkdir, writeFile, readFile, access, rm, stat } from 'node:fs/promises';
import { hostname, tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { promisify, stripVTControlCharacters } from 'node:util';
import { callHost, findHost } from '../agent-host/lib/instance.js';
import { deployment } from '../agent-host/lib/service/deploy-progress.js';
import { connect } from '../agent-host/lib/tui/link.js';

const cli = fileURLToPath(new URL('../agent-host/bin/pua.js', import.meta.url));
const exec = promisify(execFile);
async function host(t) {
  const home = await mkdtemp(join(tmpdir(), 'pua test '));
  const env = { HOME: home, PATH: process.env.PATH, PUA_NO_HOST_ENV_PROBE: '1' };
  const data = join(home, '.pua/agents');
  const bin = join(home, '.pua/bin/pua');
  const run = (...args) => exec(bin,args,{env,cwd:home}).then(({stdout})=>stdout.trim());
  t.after(async () => {
    if (await findHost(data)) await run('stop');
    await rm(home, {recursive:true,force:true});
  });
  await mkdir(data, {recursive:true});
  await writeFile(join(data, 'yarn.lock'), 'sample');
  await exec(process.execPath,[cli,'update'],{env});
  await assert.rejects(access(join(data,'host.json')), {code:'ENOENT'});
  assert.equal(await readFile(join(data,'yarn.lock'),'utf8'), 'sample');
  assert.equal((await stat(bin)).mode & 0o777,0o700);
  const start = await run('start');
  assert.match(start, /^PUA running at http:\/\/127\.0\.0\.1:\d+\/?$/);
  const rpc = async msg => {
    const response = await callHost(await findHost(data),'/pua/cli',{method:'POST',body:JSON.stringify(msg)});
    const result = await response.json();
    if (!response.ok) throw Error(result.error.message);
    return result;
  };
  return {home, bin, env, run, rpc};
}

const linux = {skip:process.platform !== 'linux', timeout:60000};
async function echoAgent(home, rpc) {
  const file = join(home, 'agent.cjs');
  await writeFile(file, `
    if(process.argv.includes('--version')) {console.log('1.0.0');process.exit();}
    const rl = require('node:readline').createInterface({input:process.stdin});
    rl.on('line',line=>{
      const {id,method,params} = JSON.parse(line);
      const reply = result=>console.log(JSON.stringify({jsonrpc:'2.0',id,result}));
      if(method==='initialize') return reply({protocolVersion:1,agentCapabilities:{},authMethods:[]});
      if(method==='session/new') return reply({sessionId:'test-'+process.pid});
      if(method==='session/prompt') {
        const update={sessionUpdate:'agent_message_chunk',content:{type:'text',text:'echo '+params.prompt.at(-1).text}};
        console.log(JSON.stringify({jsonrpc:'2.0',method:'session/update',params:{sessionId:params.sessionId,update}}));
        return reply({stopReason:'end_turn'});
      }
      if(id!=null) reply({});
    });`);
  return rpc({op:'custom-agent-add',agent:{label:'Echo',command:process.execPath,args:[file]}});
}

test('a logo-only update reaches desktop and Kitty notifications without restarting the Host', linux, async t => {
  const { home, env } = await host(t);
  const root = join(home, '.pua/host');
  const before = await findHost(join(home, '.pua/agents'));
  const link = await connect('', before);
  t.after(() => link.close());
  await writeFile(join(home, '.pua/bin/notify-send'), '#!/bin/sh\necho "$4" > "$HOME/icon"\necho 1\n', { mode: 0o700 });
  await link.call({ op: 'notifications', action: 'settings', changes: { method: 'Desktop' } });
  async function desktopIcon() {
    assert.equal((await link.call({ op: 'notifications', action: 'test' })).via, 'Desktop');
    return (await readFile(join(home, 'icon'), 'utf8')).trim();
  }
  const first = await desktopIcon();
  const source = join(home, 'update');
  const installed = join(root, 'versions', before.build);
  await cp(installed, source, { recursive: true });
  const icon = 'lib/notifications/pua.png';
  await appendFile(join(source, icon), 'updated');
  await exec(process.execPath, [join(source, 'bin/pua.js'), 'update'], { env });
  const { current } = JSON.parse(await readFile(join(root, 'state.json')));
  assert.notEqual(current.hash, before.build);
  assert.equal(current.hostBuild, before.hostBuild);
  const latest = await desktopIcon();
  assert.notEqual(latest, first);
  assert.equal(latest, join(root, 'versions', current.hash, icon));
  const { stdout } = await exec(process.execPath, ['--input-type=module', '-e', `
    import { kittyNotification } from './lib/notifications/delivery.js';
    process.stdout.write(kittyNotification('pua-a', {title:'Test', body:'Test'}, false));
  `], { env, cwd: installed });
  const parts = [...stdout.matchAll(/p=icon;([^\x1b]+)/g)].map(m => m[1]);
  assert.deepEqual(Buffer.from(parts.join(''), 'base64'), await readFile(join(source, icon)));
  assert.equal((await findHost(join(home, '.pua/agents'))).pid, before.pid);
});

test('client updates leave the Host running and Host updates wait for the last chat reader', linux, async t => {
  const { home, env, rpc } = await host(t);
  const data = join(home, '.pua/agents');
  const before = await findHost(data);
  const source = join(home, 'update');
  await cp(join(home, '.pua/host/versions', before.build), source, { recursive: true });
  const update = () => exec(process.execPath, [join(source, 'bin/pua.js'), 'update'], { env });
  const pending = async () => (await (await callHost(before, '/pua/v1/agent-host?ping=1')).json()).restarting;
  await appendFile(join(source, 'lib/tui/app.js'), '\n// updated client\n');
  await update();
  assert.notEqual(JSON.parse(await readFile(join(home, '.pua/host/state.json'))).current.hash, before.build);
  assert.equal(await pending(), false);
  const { id } = await echoAgent(home, rpc);
  const { key, instanceId } = await rpc({ op: 'open', backend: id, target: { kind: 'create', cwd: home } });
  const link = await connect('', before);
  t.after(() => link.close());
  const ready = Promise.withResolvers();
  const watching = link.call({ op: 'watch', key }, ready.resolve);
  watching.catch(ready.reject);
  assert.equal((await ready.promise).status, 'idle');
  await appendFile(join(source, 'lib/server.js'), '\n// updated host\n');
  await update();
  assert.equal(await pending(), true);
  await delay(2400);
  assert.equal((await findHost(data))?.pid, before.pid);
  assert.equal((await link.call({ op: 'attach', key })).instanceId, instanceId);
  await link.call({ op: 'detach' });
  await watching;
  link.close();
  for (let i = 0; i < 100; i++) {
    const next = await findHost(data);
    if (next && next.pid !== before.pid) {
      assert.notEqual(next.hostBuild, before.hostBuild);
      return;
    }
    await delay(100);
  }
  assert.fail('Host did not switch builds after detach');
});

test('PUA TUI submits a chat and reattaches through the same Hub as the owner API',linux,async t=>{
  const {home, run, bin, env, rpc} = await host(t);
  await rpc({op:'hive-status'});
  const changes = [];
  const observer = await connect('', await findHost(join(home, '.pua/agents')), change => changes.push(change));
  t.after(() => observer.close());
  const agent = await echoAgent(home, rpc);
  const id = agent.id;
  assert.ok(id);
  assert.ok((await rpc({op:'hive-status'})).devices[0].agents.some(agent=>agent.id===id));
  assert.match(await run('agent','list'),/Echo/);
  const catalogs = [];
  await observer.call({ op: 'catalog-watch', backend: id }, frame => catalogs.push(frame));
  const chat = spawn(bin,['chat','--agent',id],{env,cwd:home});
  let out = '';
  const exit = once(chat,'exit');
  t.after(()=>chat.kill());
  for (const pipe of [chat.stdout,chat.stderr]) pipe.on('data',b=>out+=b);
  chat.stdin.write('hello world\n');
  for (let i=0;i<100 && !out.includes('echo hello world') && chat.exitCode==null;i++) await delay(80);
  chat.stdin.end('/exit\n');
  await exit;
  assert.match(out,/echo hello world/);
  const {live} = await rpc({op:'list'});
  const attached = await rpc({op:'attach',key:live[0].key});
  assert.ok(attached.events.some(e=>e.type==='assistant.message'));
  assert.ok(changes.some(c => c.backend === id && c.catalog));
  for (let i = 0; i < 80 && !catalogs.at(-1)?.sessions?.length; i++) await delay(25);
  assert.ok(catalogs.at(-1)?.sessions?.some(s => s.id === live[0].sessionId));
  await observer.call({ op: 'catalog-watch', backend: id, active: false });
  changes.length = 0;
  await rpc({ op: 'organize', backend: id, sessionId: live[0].sessionId, action: 'pinned', value: true });
  for (let i = 0; i < 40 && !changes.length; i++) await delay(25);
  assert.deepEqual(changes, [{ op: 'host-changed', backend: id, catalog: true }]);
  await assert.rejects(run("task","list")); await assert.rejects(run("job","list"));
});

test('SSH progress animates only the current line and stops on failure', async t => {
  const writes = [];
  const output = { isTTY: true, columns: 70, write: text => writes.push(stripVTControlCharacters(text)) };
  const term = process.env.TERM;
  process.env.TERM = 'xterm';
  t.after(() => { if (term === undefined) delete process.env.TERM; else process.env.TERM = term; });
  await assert.rejects(deployment('lab', async step => {
    step('Connect SSH');
    await delay(100);
    step('Install PUA');
    throw Error('offline');
  }, output), /offline/);
  assert.match(writes.join(''), /⠋ Connect SSH.*⠙ Connect SSH.*✓ Connect SSH · \d+\.\ds\n.*✗ Install PUA/s);
  const count = writes.length;
  await delay(75);
  assert.equal(writes.length, count);
});

async function sshLab(t) {
  const home = await mkdtemp(join(tmpdir(), 'pua ssh '));
  const server = join(home, 'server');
  const env = {HOME: home, PATH: home + ':' + process.env.PATH, PUA_NO_HOST_ENV_PROBE: '1'};
  const remoteEnv = {...env, HOME: server};
  const remote = join(server, '.pua/bin/pua');
  t.after(async () => {
    if (await findHost(join(home, '.pua/agents'))) await exec(process.execPath, [cli, 'stop'], {env});
    if (await findHost(join(server, '.pua/agents'))) await exec(remote, ['stop'], {env: remoteEnv});
    await rm(home, {recursive:true,force:true});
  });
  await mkdir(server);
  await writeFile(join(home, 'ssh'), `#!/bin/sh
master=no
while [ "$1" != "--" ]; do
  case "$1" in
    -M) master=yes ;;
    -S) shift; control=$1 ;;
  esac
  shift
done
if [ "$master" = yes ]; then exec node -e 'require("node:net").createServer().listen(process.argv[1])' "$control"; fi
test -S "$control" || exit 3
case "$2" in
  lab)
    case "$3" in
      *" peer")
        if test -f "$HOME/drop-once"; then
          mv "$HOME/drop-once" "$HOME/dropped"
          echo "Peer unavailable" >&2
          exit 255
        fi ;;
    esac ;;
  broken) echo 'Connection reset by peer' >&2; exit 255 ;;
  dropped|invalid|silent)
    case "$3" in
      *"status --json"*) echo PUA:running; exit 0 ;;
      *" peer")
        read -r hello || exit 2
        if [ "$2" = dropped ]; then
          printf '{"no'; sleep 0.1; echo 'de":"remote"}'
          sleep 0.2
        elif [ "$2" = invalid ]; then echo 'invalid greeting'; sleep 0.1; fi
        echo 'Remote connection closed' >&2; exit 255 ;;
    esac ;;
  *) exit 2 ;;
esac
export HOME="$HOME/server"
cd "$HOME" || exit 1
case "$3" in *"tar -x"*) echo upload >> transfers;; esac
exec sh -c "$3"
`, {mode:0o700});
  await writeFile(join(home, 'tmux'), '#!/bin/sh\nexit 0\n', {mode:0o700});
  const run = (...args) => exec(process.execPath, [cli, ...args], {env, cwd:home});
  return {home, server, run, env};
}

test('host add and connect reuse a running SSH host without uploading it again', linux, async t => {
  const {home, server, run} = await sshLab(t);
  await mkdir(join(home,'.ssh','aliases'), {recursive:true});
  await writeFile(join(home,'.ssh/config'), 'Include aliases/*\nHost "*" !blocked\n');
  await writeFile(join(home,'.ssh/aliases/test'), 'Host="lab" second # comment\nInclude config\n');
  assert.deepEqual((await run('host','list')).stdout.trim().split(/\s+/), ['lab','second']);
  const added = await run('host', 'add', 'lab');
  assert.equal(added.stdout, '');
  assert.match(added.stderr, /✓ Connect SSH.*✓ Check remote PUA Host.*✓ Upload PUA package.*✓ Install PUA.*✓ Start PUA Host.*✓ Set up remote console/s);
  assert.doesNotMatch(added.stderr, /\x1b|running at/);
  const before = await findHost(join(server, '.pua/agents'));
  assert.ok(before);
  const transfers = await readFile(join(server, 'transfers'), 'utf8');
  await run('host', 'add', 'lab');
  await run('connect', 'lab');
  assert.equal((await findHost(join(server, '.pua/agents'))).pid, before.pid);
  assert.equal(await readFile(join(server, 'transfers'), 'utf8'), transfers);
  assert.equal(JSON.parse(await readFile(join(home, '.pua/ssh-hosts.json'), 'utf8'))[0].host, 'lab');
  const link = await run('host','link','lab','--background');
  assert.match(link.stderr, /✓ Handshake with Hive/);
  assert.match(link.stdout, /Hive connected to lab in the background/);
  assert.ok((await run('host','list')).stdout.includes(hostname() + ' (lab) Hive'));
  await run('host','unlink','lab');
  await run('--host','lab','stop');
  const stopped = await run('--host','lab','status','--json');
  assert.equal(JSON.parse(stopped.stdout).running, true);
  assert.match(stopped.stderr, /✓ Start PUA Host/);
  assert.doesNotMatch(stopped.stderr, /Upload/);
  assert.equal(await readFile(join(server, 'transfers'), 'utf8'), transfers);
});

test('two independent Hive watchers see a shared SSH lease and its last release', linux, async t => {
  const { home, run } = await sshLab(t);
  await run('start');
  const host = await findHost(join(home, '.pua/agents'));
  const a = await connect('', host), b = await connect('', host);
  const one = [], two = [];
  const waitFor = async predicate => {
    for (let i = 0; i < 160 && !predicate(); i++) await delay(50);
    assert.ok(predicate(), 'Hive did not converge');
  };
  let remote, second;
  try {
    for (const [link, events] of [[a, one], [b, two]]) {
      const initial = await link.watchHive(frame => { if (frame) events.push(frame.devices.map(d => d.name)); });
      assert.equal(initial.devices.length, 1);
    }
    remote = await connect('lab', host);
    const renamed = await remote.call({ op: 'host-name', name: 'Shared lab' });
    assert.equal(renamed.hostName, 'Shared lab');
    await waitFor(() => two.at(-1)?.includes('Shared lab'));
    assert.equal((await a.call({ op: 'hosts', action: 'list' })).hosts.find(h => h.alias === 'lab').name, 'Shared lab');
    assert.deepEqual(one.at(-1), two.at(-1));
    assert.equal(two.at(-1).length, 2);
    second = await connect('lab', host);
    await run('host', 'link', 'lab', '--background');
    remote.close();
    second.close();
    const clients = async () => (await (await callHost(host, '/pua/connections')).json()).connections;
    for (let i = 0; i < 60 && (await clients())[0]?.clients !== 1; i++) await delay(25);
    assert.equal((await clients())[0].clients, 1);
    assert.equal((await b.call({ op: 'hive-status' })).devices.length, 2);
    await a.watchHive(null);
    const last = one.length;
    await run('host', 'unlink', 'lab');
    await waitFor(() => two.at(-1)?.length === 1);
    assert.equal(one.length, last);
    assert.deepEqual(await clients(), []);
    remote = await connect('lab', host);
    await waitFor(() => two.at(-1)?.length === 2);
    remote.close();
    await waitFor(() => two.at(-1)?.length === 1);
    const gui = await callHost(host, '/pua/connections', {
      method: 'POST', body: JSON.stringify({ kind: 'ssh', alias: 'lab' }),
    });
    assert.ok(gui.ok);
    try {
      await waitFor(() => two.at(-1)?.includes('Shared lab'));
    } finally { await gui.body.cancel(); }
    await waitFor(() => two.at(-1)?.length === 1);
  } finally {
    remote?.close(); second?.close(); a.close(); b.close();
  }
});

test('a failed Hive channel recovers without reconnecting the chat transport', linux, async t => {
  const { home, run } = await sshLab(t);
  await run('start');
  await writeFile(join(home, 'drop-once'), '');
  const host = await findHost(join(home, '.pua/agents'));
  const observer = await connect('', host);
  const failed = Promise.withResolvers(), recovered = Promise.withResolvers();
  let chat;
  try {
    await observer.watchHive(frame => {
      const remote = frame?.devices[1];
      if (remote?.error) failed.resolve(remote.error);
      else if (remote) recovered.resolve();
    });
    chat = await connect('lab', host);
    assert.match(await failed.promise, /Peer unavailable/);
    const before = await chat.call({ op: 'info' });
    await recovered.promise;
    assert.deepEqual(await chat.call({ op: 'info' }), before);
  } finally {
    chat?.close();
    observer.close();
  }
});

test('SSH reuses a compatible running Host without inferring age from a build hash', linux, async t => {
  const { home, server, env, run } = await sshLab(t);
  const source = join(home, 'old');
  await cp(join(cli, '../..'), source, { recursive: true });
  const serverFile = join(source, 'lib/server.js');
  await writeFile(serverFile, (await readFile(serverFile, 'utf8')).replace('build, hostBuild, program:', "build, hostBuild: 'different', program:"));
  await exec(process.execPath, [join(source, 'bin/pua.js'), 'start'], { env: { ...env, HOME: server } });
  const data = join(server, '.pua/agents');
  const before = await findHost(data);
  assert.equal(before.hostBuild, 'different');
  const result = await run('host', 'add', 'lab');
  assert.doesNotMatch(result.stderr, /Upload PUA package/);
  const after = await findHost(data);
  assert.equal(before.client, after.client);
  assert.equal(before.pid, after.pid);
  assert.equal(after.hostBuild, before.hostBuild);
  const link = await connect('lab', await findHost(join(home, '.pua/agents')));
  try {
    assert.ok((await link.call({ op: 'hive-status' })).devices[0].id);
  } finally { link.close(); }
});

test('foreground Hive distinguishes failed SSH, bad greetings and a lost established link', linux, async t => {
  const {run} = await sshLab(t);
  const failed = async (alias, ...args) => {
    const error = await run('host','link',alias,...args).catch(e => e);
    assert.equal(error.code, 1, error.stderr);
    assert.equal(error.stdout, '');
    return error.stderr;
  };
  const broken = await failed('broken');
  assert.match(broken, /✗ Check remote PUA Host.*exit 255.*Connection reset by peer/s);
  assert.doesNotMatch(broken, /Hive connected/);
  const invalid = await failed('invalid');
  assert.match(invalid, /✗ Handshake with Hive.*Invalid Hive greeting/s);
  assert.doesNotMatch(await failed('invalid','--background'), /Hive connected/);
  assert.match(await failed('silent'), /✗ Handshake with Hive.*exit 255/s);
  const dropped = await failed('dropped');
  assert.match(dropped, /✓ Handshake with Hive.*Hive connected to dropped · Ctrl\+C.*disconnected.*exit 255.*to reconnect/s);
  assert.doesNotMatch(dropped, /deployment failed|\x1b/);
});

test('two SSH windows share an ACP history scan and recover after an initial failure', linux, async t => {
  const { home, server, run } = await sshLab(t);
  await run('start');
  const host = await findHost(join(home, '.pua/agents'));
  const a = await connect('lab', host), b = await connect('lab', host);
  try {
    const file = join(server, 'history.cjs');
    await writeFile(file, `
      if (process.argv.includes('--version')) { console.log('1.0.0'); process.exit(); }
      const fs = require('node:fs');
      const count = require('node:path').join(__dirname, 'scans');
      require('node:readline').createInterface({input:process.stdin}).on('line', line => {
        const {id, method} = JSON.parse(line);
        const reply = result => console.log(JSON.stringify({jsonrpc:'2.0',id,result}));
        if (method === 'initialize') return reply({protocolVersion:1,agentCapabilities:{sessionCapabilities:{list:{}}}});
        if (method === 'session/list') {
          fs.appendFileSync(count, 'x');
          if (fs.statSync(count).size === 1)
            return console.log(JSON.stringify({jsonrpc:'2.0',id,error:{code:-32000,message:'not ready'}}));
          return reply({sessions:['a','b'].map(sessionId => ({sessionId, cwd:__dirname, title:sessionId}))});
        }
        if (id != null) reply({});
      });`);
    const { id } = await a.call({op:'custom-agent-add', agent:{label:'History',command:process.execPath,args:[file]}});
    const one = [], two = [];
    const watch = { op: 'catalog-watch', backend: id };
    await Promise.all([a.call(watch, frame => one.push(frame)), b.call(watch, frame => two.push(frame))]);
    for (let i = 0; i < 240 && !(one.at(-1)?.sessions?.length && two.at(-1)?.sessions?.length); i++) await delay(50);
    assert.ok(one[0]?.error);
    assert.deepEqual(one, two);
    assert.deepEqual(one.at(-1).sessions.map(row => row.id).sort(), ['a', 'b']);
    assert.equal(await readFile(join(server, 'scans'), 'utf8'), 'xx');
  } finally {
    a.close();
    b.close();
  }
});

test('two viewports and the desktop directory stream converge across detach and daemon restart', linux, async t => {
  const { home, run, rpc } = await host(t);
  const data = join(home, '.pua/agents');
  const instance = await findHost(data);
  const a = await connect('', instance);
  const b = await connect('', instance);
  const { hostId, boot } = a.snapshot;
  assert.ok(hostId && boot);
  try {
    const snapshot = Promise.withResolvers();
    b.receiveState = frame => {
      if (frame.preferences.defaultAgent === 'codex') snapshot.resolve(frame);
    };
    await a.call({ op: 'preferences', changes: { defaultAgent: 'codex' } });
    assert.equal((await snapshot.promise).hostId, hostId);
    const response = await callHost(instance, '/pua/cli', {
      method: 'POST', body: JSON.stringify({ op: 'hosts', action: 'watch' }),
    });
    const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
    const records = async () => JSON.parse((await reader.read()).value).records;
    assert.deepEqual(await records(), []);
    const changed = Promise.withResolvers();
    b.directoryChanged = changed.resolve;
    const record = { id: 'work', host: 'work', auth: 'openSsh' };
    await a.call({ op: 'hosts', action: 'save', record });
    assert.equal((await records())[0].host, 'work');
    await changed.promise;
    a.close();
    await rpc({ op: 'hosts', action: 'remove', id: 'work' });
    assert.deepEqual(await records(), []);
    await reader.cancel();
    assert.deepEqual((await b.call({ op: 'hosts', action: 'directory' })).records, []);
  } finally {
    a.close();
    b.close();
  }
  await run('stop');
  await run('start');
  const c = await connect('', await findHost(data));
  try {
    assert.equal(c.snapshot.hostId, hostId);
    assert.notEqual(c.snapshot.boot, boot);
    assert.equal(c.preferences.defaultAgent, 'codex');
    assert.deepEqual((await c.call({ op: 'hosts', action: 'directory' })).records, []);
  } finally { c.close(); }
});

test('two SSH windows receive a single Host notification even after detaching the chat', linux, async t => {
  const { home, server, run } = await sshLab(t);
  await run('start');
  const host = await findHost(join(home, '.pua/agents'));
  const frames = [];
  const clients = await Promise.all([connect('', host), connect('', host)]);
  t.after(() => clients.forEach(c => c.close()));
  await clients[0].call({ op: 'notifications', action: 'settings', changes: { method: 'Terminal' } });
  for (const c of clients) {
    c.notification = frame => frames.push(frame);
    await c.call({ op: 'notifications', action: 'client', terminal: true, alias: 'lab' });
  }
  const a = await connect('lab', host);
  const b = await connect('lab', host);
  t.after(() => { a.close(); b.close(); });
  const { id } = await echoAgent(server, message => a.call(message));
  const { key } = await a.call({ op: 'open', feed: true, backend: id, target: { kind: 'create', cwd: server } });
  frames.length = 0;
  await a.call({ op: 'submit', key, input: { clientMessageId: 'push', text: 'hi' } });
  a.close();
  for (let i = 0; i < 100 && !frames.length; i++) await delay(50);
  await b.call({ op: 'attach', key });
  await delay(100);
  assert.equal(frames.length, 1);
  assert.equal(frames[0].notice.title, '✓ Turn completed');
  assert.ok(frames[0].notice.body.startsWith(hostname() + '\nEcho\n~ · '));
});
