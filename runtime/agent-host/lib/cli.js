import { randomUUID } from 'node:crypto';
import { createInterface } from 'node:readline';
import { Readable } from 'node:stream';
import { parseArgs, stripVTControlCharacters } from 'node:util';
import { DEFAULT_DATA_ROOT, findHost } from './instance.js';
import { install, start, readInstalled } from './service/install.js';
import { checkAlias } from './service/ssh.js';
import { sshClient } from './service/ssh-client.js';
import { deployment } from './service/deploy-progress.js';

export const help = `PUA
  pua [tui] [--agent ID] [--cwd PATH] [--profile NAME] [--host SSH_ALIAS]
  pua chat --agent ID [--cwd PATH] | attach KEY | restore [LAYOUT]
  pua agent list | session list [--agent ID] | attach --agent ID --session ID
  pua task list | create --lead ID [--with ID,ID@HOST] [--cwd PATH] TEXT | show ID | stop ID | say ID TEXT | rename ID TITLE | delete ID --yes
  pua job run [--name NAME] [--cwd PATH] [--slurm] -- PROGRAM ARGS...
  pua job list | logs ID | stop ID
  pua host list | add SSH_ALIAS | remove SSH_ALIAS | link SSH_ALIAS [--background] | unlink SSH_ALIAS
    link keeps Hive connected until Ctrl+C. Use --background to return to the shell.
  pua connect SSH_ALIAS | --host SSH_ALIAS COMMAND ...
  pua native codex|agy|opencode [SESSION]
  pua server start|status|stop|autostart on|off`;
const safe = s => stripVTControlCharacters(String(s)).replace(/[\x00-\x08\x0b-\x1f\x7f]/g,'');
async function request(message, signal) {
  const host = await findHost();
  if (!host) throw Error('PUA is offline. Run pua server start');
  const res = await fetch(new URL('/pua/cli',host.url), { method:'POST', signal, headers:{authorization:'Bearer '+host.token},body:JSON.stringify({ ...message, lang:'en' }) });
  if (!res.ok) throw Error((await res.json()).error.message);
  return res;
}
async function call(op, data) { return (await request({op,...data})).json(); }

async function deployHost(action, alias) {
  await deployment(alias, async step => {
    step('Connect SSH');
    const res = await request({ op: 'hosts', action, alias, progress: true });
    for await (const line of createInterface({ input: Readable.fromWeb(res.body) })) {
      const frame = JSON.parse(line);
      if (frame.error) throw Error(safe(frame.error.message));
      if (!frame.step) return;
      step(frame.step);
    }
    throw Error('PUA Host disconnected during deployment');
  });
  if (action === 'link') console.log(`Hive connected to ${alias} in the background · pua host unlink ${alias} to disconnect`);
}

async function agents() {
  const {backends,live} = await call('list');
  for (const b of backends) console.log(safe([b.id,b.label,b.status].join('  ')));
  for (const s of live) console.log(safe([s.key,s.status,s.title].join('  ')));
}
async function sessions(backend) {
  if (!backend) return console.table((await call('list')).live.map(({key,status,title})=>({key:safe(key),status,title:safe(title || '')})));
  const {sessions} = await call('sessions',{backend});
  for (const s of sessions) console.log(safe([s.id ?? s.sessionId,s.title,s.cwd].join('  ')));
}

async function job(action, args, opts) {
  const { value } = await call('job',{ action, ...opts, ...(action === 'run' ? {argv:args,cwd:opts.cwd || process.cwd()} : {id:args[0]}) });
  if (action === 'logs') process.stdout.write(safe(value.text));
  else console.log(JSON.stringify(value,null,2));
}
async function task(action,args,{lead:primary,with:others,cwd,yes} = {}) {
  if (action === 'list') return console.log(JSON.stringify(await call('room-list'),null,2));
  if (action === 'show') {
    const { messages } = await call('room-read', {room: args[0]});
    for (const {by, say} of messages) console.log(safe(by), safe(say));
    return;
  }
  if (action === 'create') {
    if (!primary || !args.length) throw Error('task create --lead ID [--with ID,ID@HOST] TEXT');
    const agents = [...new Set([primary,...(others || '').split(',').filter(Boolean)])];
    return console.log((await call('room-open',{agents,first:[primary],text:args.join(' '),cwd:cwd || process.cwd()})).room);
  }
  if (action === 'rename') return call('room-rename', { room: args.shift(), title: args.join(' ') });
  if (action === 'delete') {
    if (!yes || args.length !== 1) throw Error('This deletes the room across devices. Use pua task delete ID --yes');
    return call('room-delete', { room: args[0] });
  }
  if (!['stop','say'].includes(action)) throw Error('task list|create|show|say|stop|rename|delete');
  await call('room-'+action,{room:args.shift(),text:args.join(' ')});
}

const hints = '/agents  /sessions [id]  /use ID [cwd]  /attach KEY  /resume ID SESSION  /stop  /allow ID  /deny ID  /answer ID JSON  /ask ID TEXT  /jobs  /tasks  /exit';
function render({events = [], op, key}) {
  if (op === 'closed') console.log(safe(key)+' closed');
  for (const e of events) {
    if (e.type === 'assistant.message' || e.type === 'user.message') {
      console.log(e.type === 'user.message' ? '›' : '◆', safe((e.blocks ?? []).map(b=>b.text || '').join('') || e.text || ''));
    } else if (e.type === 'ask.request') console.log(safe(JSON.stringify(e)));
    else if (e.type === 'permission.request' || e.type === 'question.request') {
      console.log(safe(e.type), safe(JSON.stringify(e.request)));
    } else if (e.type === 'tool.call') console.log('  →',safe(e.name));
    else if (e.type === 'turn.end') console.log('  ·',safe(e.outcome ?? 'done'));
    else if (e.type === 'error') console.log(safe(e.message));
  }
}
async function tui(initial, opts) {
  let key, watch;
  const rl = createInterface({input:process.stdin,output:process.stdout});
  const prompt = () => { rl.setPrompt((key ? safe(key) : 'pua')+' › '); rl.prompt(true); };
  // Start buffering before the first asynchronous lookup, including piped commands.
  const inputs = rl[Symbol.asyncIterator]();
  async function attach(next) {
    const token = new AbortController();
    const stream = await request({op:'watch',key:next},token.signal);
    watch?.abort();
    watch = token;
    key = next;
    const frames = createInterface({input:Readable.fromWeb(stream.body)});
    frames.on('line',line=>{
      if (watch !== token) return;
      if (process.stdout.isTTY) process.stdout.write('\r\x1b[2K');
      const frame = JSON.parse(line);
      render(frame);
      if(frame.op === 'closed') key = undefined;
      prompt();
    });
    frames.on('error', e=>{if (!token.signal.aborted) console.error(safe(e.message));});
    frames.on('close',()=>{ if (watch === token && !token.signal.aborted) {key=undefined;prompt();} });
  }
  async function open(backend,cwd,sessionId) {
    const target = sessionId ? {kind:'resume',sessionId} : {kind:'create',cwd:cwd || '~'};
    return attach((await call('open',{backend,target})).key);
  }
  async function input(line) {
    if (!line) return;
    const [cmd, arg, ...rest] = line.split(/\s+/);
    switch (cmd) {
      case '/agents': return agents();
      case '/sessions': return sessions(arg);
      case '/use': return open(arg,rest.join(' '));
      case '/attach': return attach(arg);
      case '/resume': return open(arg,undefined,rest[0]);
      case '/jobs': return job('list',[],{});
      case '/tasks': return task('list',[]);
      case '/stop': {
        const {instanceId,activeTurn}=await call('attach',{key});
        if(activeTurn) return call('cancel',{key,target:{instanceId,turnToken:activeTurn.turnToken}});
        return;
      }
      case '/allow': case '/deny': return call('permission',{key,requestId:arg,decision:{kind:cmd==='/allow'?'allow-once':'reject'}});
      case '/ask': return call('ask-answer',{key,ask:arg,text:rest.join(' ')});
      case '/answer': return call('question',{key,requestId:arg,answers:JSON.parse(rest.join(' '))});
      case '/help': return console.log(hints);
    }
    if (!key) throw Error('Select an agent with /use ID or /attach KEY');
    return call('submit',{key,placement:'now',input:{clientMessageId:randomUUID(),text:line}});
  }
  try {
    console.log('PUA\n'+hints);
    if (initial) await attach(initial);
    else if (opts.agent) await open(opts.agent,opts.cwd,opts.session);
    else await agents();
    prompt();
    for await (const line of inputs) {
      if (line === '/exit') break;
      try { await input(line.trim()); } catch (e) { console.error(safe(e.message)); }
      prompt();
    }
  } finally { watch?.abort(); rl.close(); }
}

export async function client(args,version) {
  if (['--help','help','-h'].includes(args[0])) return console.log(help);
  if (['peer','relay','console'].includes(args[0])) return sshClient(args);
  if (args[0] === 'native') return (await import('./agents/native-agent.js')).nativeAgent(DEFAULT_DATA_ROOT, args.slice(1));
  if (args[0]==='restore') return (await import('./tui/config.js')).restore(args[1]);
  if (!await findHost()) {
    const boot = async step => {
      if (!await readInstalled()) {
        step?.('Install local PUA Host');
        await install({id:version});
      }
      step?.('Start local PUA Host');
      await start();
    };
    if (args[0] === 'connect' || (args[0] === 'host' && ['add','link'].includes(args[1]))) {
      await deployment('localhost', boot);
    } else await boot();
  }
  if (args[0] === 'host') {
    const [, action, alias, flag] = args;
    if (action === 'list') {
      const { hosts } = await call('hosts', { action });
      for (const row of hosts) console.log(row.saved ? '✓' : ' ', row.alias, row.linked ? 'Hive' : '');
      return;
    }
    checkAlias(alias);
    if (action === 'link' && !flag) return sshClient(args);
    if (!['add','remove','link','unlink'].includes(action) || (flag && !(action === 'link' && flag === '--background'))) {
      throw Error('host add|list|remove|link|unlink');
    }
    if (action === 'add' || action === 'link') return deployHost(action, alias);
    await call('hosts', { action, alias });
    if (action === 'unlink') console.log('Hive disconnected');
    return;
  }
  const tty=process.stdin.isTTY&&process.stdout.isTTY;
  const remoteShell=args[0]==='--host'&&(!tty||(args[2]&&!args[2].startsWith('-')&&!['tui','chat','attach'].includes(args[2])));
  if (remoteShell || args[0] === 'connect') return sshClient(args);
  const {values,positionals:[cmd='tui',action,...rest]} = parseArgs({args,allowPositionals:true,options:{
    ...Object.fromEntries(['agent','cwd','session','lead','with','name','host','profile','model','effort','mode'].map(key=>[key,{type:'string'}])),slurm:{type:'boolean'},yes:{type:'boolean'},
  }});
  if(tty&&['tui','chat','attach'].includes(cmd)) {
    const {renderer,terminal}=await import('./tui/start.js');
    const bin=renderer();
    if(bin) return terminal(bin,{...values,key:action},version);
    if(values.host)return sshClient(args);
    if(values.profile) throw Error('Install the PUA TUI package to use profiles');
  }
  if (cmd === 'agent') return agents();
  if (cmd === 'session') return sessions(values.agent);
  if (cmd === 'job') return job(action,rest,values);
  if (cmd === 'task') return task(action,rest,values);
  if (['tui','attach','chat'].includes(cmd)) return tui(action,values);
  throw Error(help);
}
