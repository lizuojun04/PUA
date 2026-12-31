import { stripVTControlCharacters } from 'node:util';
import { fork, spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { hostCommand } from '../../login-process.js';
import { piEvents } from './events.js';

const extension = fileURLToPath(new URL('./mcp.js', import.meta.url));
const modelId = model => model && model.provider + '/' + model.id;

function runCatalog(host, op, fields) {
  const child = fork(new URL('./catalog.js', import.meta.url), [], {
    env: host.env, execArgv: [], stdio: ['ignore','ignore','ignore','ipc'], timeout: 30000,
  });
  return new Promise((resolve,reject) => {
    child.on('error',reject);
    child.once('message', ({result,error}) => {
      if (error) reject(new Error(error));
      else resolve(result);
    });
    child.once('close', () => reject(new Error('Pi SDK helper stopped')));
    child.send({ entry:host.entry, op, ...fields });
  });
}

export function piBackend({ module, id }) {
  function locate(host) {
    const options = { env:host.env, overridePath:host.executableOverride, locateExecutable:module.locateExecutable };
    const command = hostCommand('pi', 'Pi', options);
    return { command, entry:command.at(-1), env:host.env };
  }
  let catalogHost = {env:process.env};
  return {
    id, descriptor:{ label:'Pi' },
    async detect(host) {
      catalogHost = {env:host.env, executableOverride:host.executableOverride};
      let entry;
      try { ({entry} = locate(host)); }
      catch (e) { return { installed:false, diagnostic:e.message }; }
      return { installed:true, cliFound:true, executablePath:entry, version:module.readPackageVersion(entry) };
    },
    catalog: {
      actions: () => ({ fork:true, rename:true }),
      delete: (sessionId,cwd) => runCatalog(locate(catalogHost),'delete',{sessionId,cwd}),
      list: ({cwd} = {}) => runCatalog(locate(catalogHost),'list',{cwd}),
      async preview(sessionId,{cwd,limit}) {
        const {entries,hasEarlier} = await runCatalog(locate(catalogHost),'preview',{cwd,sessionId,limit});
        const events = [];
        piEvents((...rows) => events.push(...rows)).replay(entries);
        return {events,hasEarlier};
      },
    },
    async open(target,host) {
      catalogHost = {env:host.env, executableOverride:host.executableOverride};
      const spec = locate(host);
      const saved = target.kind === 'resume' && await runCatalog(spec,'locate',target);
      const cwd = saved?.cwd || target.cwd || host.cwd;
      const [file,...args] = spec.command;
      args.push(...host.launchArgs ?? [], '--mode','rpc');
      if (saved) args.push('--session',saved.file);
      const servers = host.mcpServers;
      if (servers?.length) args.push('--extension',extension);
      const child = spawn(file,args,{ cwd,env:spec.env,stdio:['pipe','pipe','pipe', servers?.length ? 'pipe' : 'ignore'] });
      if (servers?.length) {
        child.stdio[3].on('error', () => {});
        child.stdio[3].end(JSON.stringify(servers));
      }
      const session = piSession(id, child, spec, cwd, host);
      try {
        const timeout = setTimeout(() => child.kill(), 30000);
        try { await session.initialize(target); }
        finally { clearTimeout(timeout); }
        return session;
      } catch (error) { await session.dispose(); throw error; }
    },
  };
}

function piSession(id,child,spec,cwd,host) {
  const listeners = new Set(), seed = [], pending = new Map(), dialogs = new Map();
  let ready = false, serial = 0, state, levels, status = 'starting', closing;
  const emit = (...rows) => {
    if (!ready) seed.push(...rows);
    else for (const listener of listeners) listener(rows,{replay:false});
  };
  const transcript = piEvents(emit);
  const setStatus = value => {
    if (status !== value && status !== 'disposed') {
      status = value;
      emit({type:'session.status', status});
    }
  };
  const ended = new Promise(resolve => child.once('close',resolve));
  function disconnect(error) {
    for (const task of pending.values()) task.reject(error);
    pending.clear();
    for (const { timer } of dialogs.values()) clearTimeout(timer);
    dialogs.clear();
    if (!closing && ready && status !== 'disposed') emit({type:'notice', level:'error', text:error.message});
    setStatus('disposed');
  }
  child.on('error',disconnect);
  child.stdin.on('error',disconnect);
  child.stderr.setEncoding('utf8').on('data', data => host.stderr?.(data.trim()));
  child.once('close', () => disconnect(new Error('Pi RPC stopped')));
  const write = data => child.stdin.write(JSON.stringify(data)+'\n');
  function call(type, params = {}) {
    if (!child.stdin.writable || status === 'disposed') return Promise.reject(new Error('Pi is closed'));
    const id = String(++serial);
    return new Promise((resolve,reject) => {
      pending.set(id,{resolve,reject});
      write({id,type,...params});
    });
  }
  function answer(id, data) {
    const dialog = dialogs.get(id);
    if (!dialog) return;
    const value = data?.answers?.[0]?.selected?.[0] ?? data?.answers?.[0]?.custom;
    if (value !== undefined && dialog.options && !dialog.options.includes(value)) throw new Error('Invalid Pi choice');
    clearTimeout(dialog.timer);
    dialogs.delete(id);
    write({type:'extension_ui_response',id,...(value === undefined ? {cancelled:true} :
      dialog.method === 'confirm' ? {confirmed:value === 'Yes'} : {value})});
    emit({type:'question.settled', requestId:id});
    if (!dialogs.size) setStatus(dialog.status);
  }
  const widgets = new Map();
  function setDisplay(method, key, value, placement) {
    const nativeKind = 'extension.' + method;
    const id = JSON.stringify([method, key]);
    const text = value == null ? '' : stripVTControlCharacters(value);
    const label = key + (placement ? ' · ' + placement : '');
    if (!text && !widgets.has(id)) return;
    if (text) widgets.set(id, { label, text });
    else widgets.delete(id);
    emit({ type: 'native.message', nativeKind, nativeId: key, label, text, removed: !text });
  }
  function ui(event) {
    const { id,method,title,message,timeout } = event;
    if (!['select','confirm','input','editor'].includes(method)) {
      if (method === 'setWidget') setDisplay('widget', event.widgetKey, event.widgetLines?.join('\n'), event.widgetPlacement ?? 'aboveEditor');
      if (method === 'setStatus') setDisplay('status', event.statusKey, event.statusText);
      if (method === 'setTitle') setDisplay('title', 'Terminal title', title);
      if (method === 'set_editor_text') setDisplay('draft', 'Suggested input', event.text);
      if (method === 'notify') emit({type:'notice',text:message,level:event.notifyType});
      return;
    }
    const options = method === 'confirm' ? ['Yes','No'] : event.options;
    const timer = timeout && setTimeout(() => answer(id), timeout);
    dialogs.set(id,{ method,options,timer,status:dialogs.values().next().value?.status ?? status });
    setStatus('requires-action');
    emit({type:'question.request', request:{ requestId:id,questions:[{ id,header:title,question:message || title,
      detail:event.prefill || event.placeholder, options:(options ?? []).map(label => ({label})),
      multiSelect:false,hideCustomInput:!!options }] }});
  }
  createInterface({input:child.stdout}).on('line', line => {
    try {
      const event = JSON.parse(line);
      if (event.type === 'response') {
        const task = pending.get(event.id);
        if (!task) return;
        pending.delete(event.id);
        if (event.success) task.resolve(event.data);
        else task.reject(new Error(event.error));
      } else if (event.type === 'extension_ui_request') ui(event);
      else {
        if (event.type === 'agent_start') setStatus('running');
        transcript.receive(event);
        if (event.type === 'agent_settled') setStatus('idle');
      }
    } catch (e) { host.warn?.('Pi event: ' + e.message); }
  });
  const refresh = async () => {
    state = await call('get_state');
    levels = (await call('get_available_thinking_levels')).levels;
  };
  const models = {
    current: () => ({model:modelId(state.model)}),
    async list() {
      return (await call('get_available_models')).models.map(m => ({id:modelId(m),label:m.name || m.id}));
    },
    async set({model}) {
      const index = model.indexOf('/');
      await call('set_model',{provider:model.slice(0,index),modelId:model.slice(index+1)});
      await refresh();
      emit({type:'model.changed',model:modelId(state.model)}, {type:'effort.changed',effort:state.thinkingLevel,levels});
    },
  };
  return {
    get status() { return status; },
    get ref() { return {backendId:id,sessionId:state.sessionId}; },
    cwd,
    async initialize(target) {
      await refresh();
      if (!state.sessionId || target.kind === 'resume' && state.sessionId !== target.sessionId)
        throw new Error('Pi opened a different session');
      status = dialogs.size ? 'requires-action' : state.isStreaming ? 'running' : 'idle';
      for (const dialog of dialogs.values()) dialog.status = state.isStreaming ? 'running' : 'idle';
      emit({type:'session.ready',cwd,sessionId:state.sessionId,model:modelId(state.model),effort:state.thinkingLevel});
      if (state.sessionName) emit({type:'session.title', title:state.sessionName});
      if (target.kind === 'resume') {
        const {entries,leafId} = await call('get_entries');
        const index = new Map(entries.map(e => [e.id,e]));
        const branch = [];
        for (let e = index.get(leafId); e; e = index.get(e.parentId)) branch.push(e);
        transcript.replay(branch.reverse());
      }
    },
    history() { ready = true; return Promise.resolve(seed.splice(0)); },
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    capabilities:{
      native: {rpc:call, widgets}, steer:true, steerImages:true, models,
      images: { limits:{mediaTypes:['image/jpeg','image/png','image/webp','image/gif']} },
      questions: { respond:answer,cancel:id => answer(id) },
      commands: { list:async () => (await call('get_commands')).commands.map(({name,description,source}) =>
        ({name,description,...(source === 'extension' && {acceptsImages:false})})) },
      compact: { async run() {
        emit({type:'compaction.start',trigger:'manual'});
        try {
          const result = await call('compact');
          emit({type:'compaction.end',ok:true,summary:result?.summary});
        } catch (error) {
          emit({type:'compaction.end',ok:false,error:error.message});
          throw error;
        }
      } },
      rename: { rename: name => call('set_session_name',{name}) },
      fork: { fork:(anchor,title) => runCatalog(spec,'fork',{cwd,sessionId:state.sessionId,anchor,title}) },
      effort: {
        current:() => state.thinkingLevel, levels:() => levels,
        async set(level) {
          await call('set_thinking_level',{level});
          await refresh();
          emit({type:'effort.changed',effort:state.thinkingLevel,levels});
        },
      },
    },
    async submit(input, placement = 'turn') {
      const images = await Promise.all((input.images ?? []).map(async image =>
        ({type:'image',mimeType:image.mediaType,data:(await image.read()).toString('base64')})));
      const row = {...input,placement};
      transcript.pending.push(row);
      let queued = false;
      try {
        const result = await call('prompt',{message:input.text,images,...(placement !== 'turn' &&
          {streamingBehavior:placement === 'steer' ? 'steer' : 'followUp'})});
        if (result?.disposition !== 'handled') { queued = true; return {accepted:true}; }
        emit({type:'command.result',id:input.clientMessageId,name:input.text.split(/\s+/)[0].slice(1),text:'',time:Date.now()});
        return {accepted:true,command:true};
      } finally {
        if (!queued) {
          const index = transcript.pending.indexOf(row);
          if (index >= 0) transcript.pending.splice(index,1);
        }
      }
    },
    async cancel() {
      for (const id of dialogs.keys()) answer(id);
      await call('abort');
      return {outcome:'confirmed'};
    },
    async dispose() {
      if (!closing) {
        closing = ended;
        child.stdin.end();
        const stop = setTimeout(() => child.kill('SIGKILL'),5000);
        await ended;
        clearTimeout(stop);
      }
      await closing;
    },
  };
}
