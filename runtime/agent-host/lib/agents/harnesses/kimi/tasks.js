import { nativeSession } from './native.js';
import { sessionControl } from './kap.js';
import { join } from 'node:path';
import { open, readdir, readFile } from 'node:fs/promises';
import { action, panel, select, text } from '../../session-panels.js';

async function entries(dir) {
  try { return await readdir(dir,{withFileTypes:true}); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
}

async function readTasks(root, id) {
  const tasks = new Map();
  if (!/^[\w-]+$/.test(id)) return tasks;
  for (const dir of await entries(root)) {
    if (!dir.isDirectory()) continue;
    const session = join(root, dir.name, id);
    const agents = await entries(join(session, 'agents'));
    const paths = agents.filter(d => d.isDirectory()).map(d => [d.name, join(session,'agents',d.name)]);
    for (const [agent, folder] of [...paths,['main',session]]) {
      for (const file of await entries(join(folder,'tasks'))) {
        if (!file.isFile() || !file.name.endsWith('.json')) continue;
        let task;
        try { task = JSON.parse(await readFile(join(folder,'tasks',file.name),'utf8')); }
        catch (e) { if (e.code === 'ENOENT' || e instanceof SyntaxError) continue; throw e; }
        if (!/^[a-z0-9]+(?:-[a-z0-9]+)*-[0-9a-z]{8}$/.test(task?.taskId) || task.taskId + '.json' !== file.name || !task.status) continue;
        const key = agent + '/' + task.taskId;
        if (!tasks.has(key)) tasks.set(key, { ...task, log: join(folder, 'tasks', task.taskId, 'output.log') });
      }
    }
    if (agents.length || tasks.size) break;
  }
  return tasks;
}

export function taskMonitor() {
  const provider = nativeSession();
  let timer, stopped, read, polling;
  const states = new Map();
  const schedule = () => {
    if (stopped || !read || timer) return;
    timer = setTimeout(() => {
      timer = undefined;
      read().catch(() => {});
    }, 3000).unref();
  };
  return {
    sessionLaunch: provider.sessionLaunch,
    dispose() { stopped = true; clearTimeout(timer); },
    update({ method, params }) {
      const running = params?.update?._meta?.puaExternalTurn;
      if (typeof running === 'boolean') {
        if (!running) schedule();
        return {running};
      }
      if (method === 'session/prompt' || ['tool_call','tool_call_update'].includes(params?.update?.sessionUpdate)) schedule();
    },
    async capabilities(context) {
      const {sessionId,emit,env} = context;
      let controls;
      const root = join(env.KIMI_CODE_HOME || join(env.HOME, '.kimi-code'), 'sessions');
      async function refresh() {
        const tasks = call ? new Map((await call('tasks')).map(t => [t.agentId + '/' + t.taskId, t])) :
          await readTasks(root, sessionId);
        await controls.goals?.get();
        const events = [];
        for (const [key,t] of tasks) {
          if (states.get(key) === t.status) continue;
          if (!states.has(key) || t.status === 'running')
            events.push({ type:'task.start', taskId:key, kind:t.kind, description:t.description, background:true });
          if (t.status !== 'running') events.push({ type:'task.end', taskId:key, status:t.status, summary:t.stopReason });
          states.set(key,t.status);
        }
        for (const [key,status] of states) if (!tasks.has(key)) {
          if (status === 'running') events.push({ type: 'task.end', taskId: key, status: 'unknown' });
          states.delete(key);
        }
        if (!stopped && events.length) emit(events);
        return tasks;
      }
      read = () => polling ??= refresh().finally(() => {
        polling = undefined;
        if ([...states.values()].includes('running')) schedule();
      });
      const call = provider.bind(sessionId);

      controls = sessionControl(context,root,read,call);
      await read().catch(() => {});
      const actions = call && {
        stop: async key => {
          if ((await read()).get(key)?.status !== 'running') return false;
          const result = await call('stop', key);
          await read();
          return result;
        },
        readOutput: async key => (await read()).has(key) ? call('output', key) : null,
      };
      const audio = call && await call('audio');
      return { ...controls, ...(call && { tasks: actions,
        supportsAudio: model => audio.models.includes(model?.replace(/,thinking$/, '') ?? audio.current) }),
        native:{ readTasks:read, stopTask:actions?.stop, output:actions?.readOutput } };
    },
  };
}

export function panels({readTasks, stopTask, output}) {
  if (!readTasks) return [];
  const title = 'Background tasks';
  async function list() {
    const tasks = await readTasks();
    return { title, state: tasks, components: tasks.size ? [
      { type:'table', columns:['Agent / Task','Status','Description'],
        rows:[...tasks].map(([key,t])=>[key,t.status,t.description ?? '']) },
      select('task', 'Task', [...tasks.keys()]),
    ] : [text('Tasks','No recorded tasks.')],
    actions: [action('refresh','Refresh'), ...(tasks.size ? [action('output', 'Show recent output')] : []),
      ...(stopTask && [...tasks.values()].some(t => t.status === 'running')
        ? [action('stop', 'Stop task', 'Stop this background task?')] : [])] };
  }
  return [panel('background', title, list, async ({action: id, values, state}) => {
    if (id === 'refresh') return list();
    const task = state.get(values.task);
    if (id === 'stop') {
      if (task.status !== 'running') throw new Error('This task has ended');
      if (!await stopTask(values.task)) throw new Error('Task not found');
      return list();
    }
    if (output) return { title, components:[text(values.task, await output(values.task) || 'No output recorded.')],
      actions:[action('refresh','Back to tasks')] };
    const file = await open(task.log, 'r').catch(error => {
      if (error.code !== 'ENOENT') throw error;
    });
    let content = 'No output recorded.';
    try {
      if (file) {
        const { size } = await file.stat();
        const tail = Buffer.alloc(Math.min(size, 64 * 1024));
        const { bytesRead } = await file.read(tail, 0, tail.length, size - tail.length);
        let start = 0;
        while (start < bytesRead && (tail[start] & 0xc0) === 0x80) start++;
        content = (size > tail.length ? '…' : '') + tail.toString('utf8', start, bytesRead);
      }
    } finally { await file?.close(); }
    return { title, components:[text(values.task,content)], actions:[action('refresh','Back to tasks')] };
  })];
}
