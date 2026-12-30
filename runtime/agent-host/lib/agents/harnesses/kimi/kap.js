import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { open, readdir } from 'node:fs/promises';
import { join } from 'node:path';

async function withServer(launch, abort, sessionId, action) {
  const signal = AbortSignal.any([abort, AbortSignal.timeout(30000)]);
  const {command, args, cwd, env} = launch;
  const child = spawn(command, [...args.slice(0,args.indexOf('acp')), 'web','--port','0','--json'],
    {env,cwd,stdio:['ignore','pipe','ignore']});
  const stopped = new Promise(resolve => child.once('close',resolve));
  const stop = () => child.kill();
  signal.addEventListener('abort',stop,{once:true});
  try {
    await once(child,'spawn');
    const lines = createInterface({input:child.stdout});
    for await (const line of lines) {
      if (!line.startsWith('{')) continue;
      const { origin,token } = JSON.parse(line);
      if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(origin) || !token) throw new Error('Invalid Kimi endpoint');
      const url = origin + '/api/v1/sessions/' + encodeURIComponent(sessionId);
      return await action(async (path,body) => {
        const res = await fetch(url + path, {signal,redirect:'error',headers:{
          authorization:'Bearer '+token,'content-type':'application/json',
          'x-kimi-caller-client-kind':'acp',connection:'close',
        },...(body && {method:'POST',body:JSON.stringify(body)})});
        const reply = await res.json();
        if (!res.ok || reply.code !== 0) throw new Error('Kimi refused the session operation (' + (reply.code ?? res.status) + ')');
        return reply.data;
      });
    }
    signal.throwIfAborted();
    throw new Error('Kimi stopped before opening its local API');
  } finally {
    signal.removeEventListener('abort',stop);
    stop();
    const force = setTimeout(() => child.kill('SIGKILL'),5000);
    await stopped;
    clearTimeout(force);
  }
}

async function forkPoint(call, {userId,replyId}) {
  const live = /^msg_(\d+)_\d+/.exec(replyId);
  let before;
  for (;;) {
    const suffix = before === undefined ? '' : '&before_ordinal=' + before;
    const {turns,has_more} = await call('/agents/main/turns?page_size=50' + suffix);
    const match = turns.find(t => live ? t.turn_number === Number(live[1]) :
      t.items.some(item => item.type === 'user_message' && item.prompt_ids?.includes(userId)));
    if (match?.status === 'ended') return match.ordinal;
    if (!has_more || !turns.length || turns[0].ordinal === before) throw new Error('Kimi could not locate this completed turn');
    before = turns[0].ordinal;
  }
}

function goalReader(root, sessionId, emit) {
  let file, offset = 0, inode, goal, reported, pending;
  async function read() {
    if (!file) {
      for (const entry of await readdir(root,{withFileTypes:true})) {
        if (!entry.isDirectory()) continue;
        const path = join(root,entry.name,sessionId,'agents','main','wire.jsonl');
        try { const fd = await open(path,'r'); await fd.close(); file = path; break; }
        catch (error) { if (error.code !== 'ENOENT') throw error; }
      }
    }
    if (!file) return;
    const fd = await open(file,'r');
    try {
      const {ino,size} = await fd.stat();
      if (inode !== ino || size < offset) { inode = ino; offset = 0; goal = undefined; }
      if (size > offset) {
        const stream = fd.createReadStream({start:offset,end:size-1,autoClose:false});
        const parts = [];
        for await (const chunk of stream) {
          let start = 0, end;
          while ((end = chunk.indexOf(10,start)) >= 0) {
            const suffix = chunk.subarray(start,end);
            const row = parts.length ? Buffer.concat([...parts,suffix]) : suffix;
            parts.length = 0;
            offset += row.length + 1;
            start = end + 1;
            if (!row.includes('"goal.')) continue;
            const event = JSON.parse(row);
            if (event.type === 'goal.clear') goal = undefined;
            if (event.type === 'goal.create') goal = {id:event.goalId,objective:event.objective,phase:'active'};
            if (event.type === 'goal.update' && goal) {
              goal = {...goal, objective:event.objective ?? goal.objective,phase:event.status ?? goal.phase};
            }
          }
          if (start < chunk.length) parts.push(chunk.subarray(start));
        }
      }
    } finally { await fd.close(); }
    if (reported !== goal) {
      reported = goal;
      emit([{type:'goal.change',operation:goal ? 'update' : 'clear',goal}]);
    }
  }
  return () => pending ??= read().finally(() => { pending = undefined; });
}

function liveGoals(call, emit) {
  let signature = 'null';
  const update = async (action, args) => {
    const { goal: value } = await call(action, args);
    const goal = value && { id: value.goalId, phase: value.status, objective: value.objective,
      budget: { ...value.budget, tokensUsed: value.tokensUsed }, iterations: value.turnsUsed, lastReason: value.terminalReason };
    const key = JSON.stringify(goal ?? null);
    if (signature !== key) {
      signature = key;
      emit([{ type: 'goal.change', operation: goal ? 'update' : 'clear', goal }]);
    }
  };
  return { tokenBudget: true, ...Object.fromEntries(['get', 'set', 'replace', 'pause', 'resume', 'clear'].map(action =>
    [action, (objective, options) => update(action, { objective, ...options })])) };
}

export function sessionControl(context,root,tasks,call) {
  const {init,sessionId,emit,releaseFor} = context;
  const caps = init?.agentCapabilities?.sessionCapabilities;
  const [major,minor] = init?.agentInfo?.version?.split('.').map(Number) ?? [];
  if (init?.agentInfo?.name !== 'Kimi Code CLI' || !(major > 2 || major === 2 && minor >= 11) ||
      !caps?.close || !caps.resume || !/^[\w-]+$/.test(sessionId)) return {};
  async function run(operation) {
    if ([...(await tasks()).values()].some(task => task.status === 'running'))
      throw new Error('Wait for Kimi background tasks to finish first');
    return releaseFor((launch,signal) => withServer(launch,signal,sessionId,operation));
  }
  const get = goalReader(root,sessionId,emit);
  const update = async agent_config => {
    await run(call => call('/profile',{agent_config}));
    await get();
  };
  return {
    rename: { async rename(title) {
      const result = await run(call => call('/profile',{title}));
      if (result.session?.title !== title) throw new Error('Kimi did not save this title');
    } },
    fork: { fork:(anchor,title) => run(async call => {
      const turn_index = await forkPoint(call,anchor);
      const child = await call(':fork',{turn_index,title});
      if (!child.id || child.id === sessionId) throw new Error('Kimi did not return a new session');
      return {sessionId:child.id};
    }) },
    goals: call ? liveGoals(call, emit) : {
      get,
      set:goal_objective => update({goal_objective}),
      replace:goal_objective => update({goal_control:'edit',goal_objective}),
      pause:() => update({goal_control:'pause'}),
      clear:() => update({goal_control:'cancel'}),
    },
  };
}
