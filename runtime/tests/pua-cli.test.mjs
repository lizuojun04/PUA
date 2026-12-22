import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { appendFile, cp, mkdtemp, mkdir, writeFile, readFile, access, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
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
test('PUA user installation keeps jobs through host restarts and stops a process group',linux,async t => {
  const {run,home,rpc} = await host(t);
  async function waitForExit(id) {
    for(let i=0; i<100; i++) {
      const {value} = await rpc({op:'job',action:'list'});
      if(value.find(job=>job.id===id).state!=='running') return;
      await delay(50);
    }
    assert.fail('worker did not finish');
  }
  await assert.rejects(run('host','add','../wrong'), /SSH alias/);
  await assert.rejects(run('host','link','--background'), /SSH alias/);
  const {id} = JSON.parse(await run('job','run','--','/bin/sh','-c',
    'echo begin; for n in $(seq 1 200); do if [ -f go ]; then echo end; exit; fi; sleep 0.1; done; exit 1'));
  await run('stop');
  await run('start');
  assert.equal(JSON.parse(await run('job','list'))[0].state,'running');
  await writeFile(join(home,'go'),'');
  await waitForExit(id);
  assert.equal(await run('job','logs',id),'begin\nend');
  const next = JSON.parse(await run('job','run','--','sleep','20'));
  await run('job','stop',next.id);
  await waitForExit(next.id);
  const [second,first] = JSON.parse(await run('job','list'));
  assert.equal(first.state,'completed');
  assert.equal(second.state,'cancelled');
  await assert.rejects(run('job','logs','../bad'), /invalid job id/);
});

test('PUA uses the scheduler job id for queue, cancellation and accounting',linux,async t=>{
  const {home,run,env} = await host(t);
  await run('stop');
  const scripts = {
    sbatch: 'test "$1" = --parsable && test "$6" = -- && test "$7" = "./batch file.sh" || exit 2; echo "412;test"',
    squeue: 'test "$3" = 412 || exit 2; if [ ! -f "$HOME/cancelled" ]; then echo PENDING; fi',
    scancel: 'test "$1" = 412 || exit 2; touch "$HOME/cancelled"',
    sacct: 'test "$3" = 412 || exit 2; echo "CANCELLED|0:15"',
  };
  for (const [cmd,body] of Object.entries(scripts)) {
    await writeFile(join(home,cmd),'#!/bin/sh\n'+body+'\n',{mode:0o700});
  }
  env.PATH = home+':'+env.PATH;
  await run('start');
  const job = JSON.parse(await run('job','run','--slurm','--','./batch file.sh'));
  assert.equal(job.slurm,'412');
  assert.equal(JSON.parse(await run('job','list'))[0].schedulerState,'PENDING');
  await run('job','stop',job.id);
  const [finished] = JSON.parse(await run('job','list'));
  assert.equal(finished.state,'cancelled');
  assert.equal(finished.exit,'0:15');
});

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
  await rpc({op:'room-list'});
  const agent = await echoAgent(home, rpc);
  const id = agent.id;
  assert.ok(id);
  assert.ok((await rpc({op:'room-list'})).agents.some(agent=>agent.id===id));
  assert.match(await run('agent','list'),/Echo/);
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
  const room = await run('task','create','--lead',id,'verify');
  assert.ok((await run('task','show',room)).includes('verify'));
  await run('task','stop',room);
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
  lab) ;;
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
  assert.equal(await readFile(join(home, '.pua/hosts/lab'), 'utf8'), 'lab');
  const link = await run('host','link','lab','--background');
  assert.match(link.stderr, /✓ Handshake with Hive/);
  assert.match(link.stdout, /Hive connected to lab in the background/);
  assert.match((await run('host','list')).stdout, /lab Hive/);
  await run('host','unlink','lab');
  await run('--host','lab','stop');
  const stopped = await run('--host','lab','status','--json');
  assert.equal(JSON.parse(stopped.stdout).running, true);
  assert.match(stopped.stderr, /✓ Start PUA Host/);
  assert.doesNotMatch(stopped.stderr, /Upload/);
  assert.equal(await readFile(join(server, 'transfers'), 'utf8'), transfers);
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
