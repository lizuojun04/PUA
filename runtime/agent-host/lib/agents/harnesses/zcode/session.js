import { panel, text, input, action, select, done } from '../../session-panels.js';
import { prepareSession } from './deletion.js';
import { AgentError } from '../../errors.js';

const timeout = ms => AbortSignal.timeout(ms);
const countOf = count => ({ type: 'background.count', count });

export function extension(goals) {
  let goalTimer, readGoal, renaming;
  let disposed = false, timer, query, emit, page, pageMeta;
  let generation = 0, lastCount = 0, reload, rewinding = false;
  const tasks = new Map(), tracked = new Set();
  const handles = new Map();
  const turnMethods = new Set();
  const schedule = () => {
    clearTimeout(timer);
    if (lastCount && query && !disposed) timer = setTimeout(() => refresh().catch(() => schedule()), 5000).unref();
  };
  const count = value => {
    lastCount = value;
    generation++;
    schedule();
    return countOf(value);
  };
  async function refresh() {
    const at = generation;
    const result = await query();
    if (disposed || generation !== at) return result;
    const events = [count(result.count)];
    for (const [callId, taskId] of tasks) {
      if (result.callIds.includes(callId)) { tracked.add(callId); continue; }
      if (!tracked.delete(callId)) continue;
      events.push({ type: 'task.end', taskId, status: 'ended' });
      tasks.delete(callId);
    }
    emit(events);
    return result;
  }
  async function syncGoal() {
    clearTimeout(goalTimer);
    if (!readGoal || disposed) return;
    try { await readGoal(); }
    catch { return; }
    finally {
      clearTimeout(goalTimer);
      if (!disposed) goalTimer = setTimeout(syncGoal, 30000).unref();
    }
  }
  function taskEvents(update) {
    const events = [];
    const meta = update._meta;
    const pending = meta?.zcode?.pendingBackgroundWork;
    if (Number.isInteger(pending)) events.push(count(pending));
    const task = meta?.backgroundTask;
    const id = task?.taskId;
    if (!id) return events;
    const callId = update.toolCallId;
    if (['completed', 'failed'].includes(update.status) || task.cancelled || task.shutdown) {
      tasks.delete(callId);
      tracked.delete(callId);
      events.push({ type: 'task.end', taskId: id, status: task.cancelled || task.shutdown ? 'stopped' : update.status,
        summary: task.resultText });
      if (query) void refresh().catch(() => schedule());
    } else if (!tasks.has(callId)) {
      tasks.set(callId, id);
      events.push({ type: 'task.start', taskId: id, kind: task.toolName, description: task.description || update.title || id });
    }
    return events;
  }
  function remember(update) {
    const id = update._meta?.zcode?.mid;
    if (id && update.sessionUpdate === 'user_message_chunk')
      handles.set(id, (handles.get(id) ?? '') + (update.content?.text ?? ''));
  }
  return {
    prepareSession,
    dispose() { disposed = true; clearTimeout(timer); clearTimeout(goalTimer); },
    update({ method, params, sessionId }) {
      if (turnMethods.has(method)) {
        if (params.running === false) void syncGoal();
        if (params.running === false && rewinding) {
          rewinding = false;
          queueMicrotask(() => reload().then(({ state, updates }) => {
            pageMeta = state.replayMeta;
            handles.clear();
            for (const event of updates) remember(event);
          }).catch(() => emit([{ type: 'notice', level: 'warning',
            text: 'The native session changed. Reopen it to refresh its history.' }])));
        }
        return { running: params.running, usage: params.usage };
      }
      const update = params?.update;
      if (!update) return;
      if (renaming && params.sessionId === sessionId) {
        if (update.sessionUpdate === 'agent_message_chunk') return { consume:true };
        if (update.sessionUpdate === 'session_info_update' && update.title === renaming.title) {
          renaming.saved = true;
          return { consume:true };
        }
      }
      const meta = update._meta?.zcode;
      if (meta?.earlierPage) {
        page?.push(update);
        return { consume: true };
      }
      remember(update);
      return { events: taskEvents(update) };
    },
    async capabilities(context) {
      const { init, request, state, readPage } = context;
      if (init.agentInfo?.name !== 'zcode-acp-server') return {};
      const flags = init.agentCapabilities?._meta?.zcode;
      const result = await goals(context);
      if (context.service?.remove) result.deleteSession = () => context.whileIdle(async () => {
        if (query && (await refresh()).count) throw new AgentError('session-active', 'Stop ZCode background tasks first.');
        const warning = await context.service.remove(context.sessionId);
        if (warning) context.emit([{ type: 'notice', level: 'warning', text: warning }]);
      });
      const has = name => context.commands?.().some(command => command.name === name);
      if (has('rename')) result.rename = {
        rename: title => context.whileIdle(async () => {
          if (!has('rename') || /[\r\n]/.test(title)) throw new Error('A single-line ZCode title is required');
          renaming = { title, saved:false };
          try {
            const reply = await request('session/prompt', {prompt:[{type:'text',text:'/rename ' + title}]}, timeout(30000));
            if (reply.stopReason !== 'end_turn' || !renaming.saved) throw new Error('ZCode did not confirm the new title');
          } finally { renaming = undefined; }
        }),
      };
      if (has('compact')) result.compact = {
        run: () => context.whileIdle(async () => {
          const reply = await request('session/compact', {}, timeout(300000));
          if (reply.__lockTimeout || reply.__compactFailed) throw new Error('ZCode could not complete compaction');
        }),
      };
      readGoal = result.goals?.get;
      if (readGoal) goalTimer = setTimeout(syncGoal, 30000).unref();
      if (!flags) return result;
      emit = context.emit;
      for (const method of flags.turnState ?? []) turnMethods.add(method);
      const native = { usage: () => request('account/usage_stats', {}, timeout(15000)) };
      if (flags.pendingBackgroundWork === '_zcode/pendingBackgroundWork') {
        query = () => request(flags.pendingBackgroundWork, {}, timeout(5000));
        native.pending = refresh;
        result.tasks = {
          async stop(taskId) {
            if (![...tasks.values()].includes(taskId)) return false;
            const reply = await request('session/cancelBackgroundTask', { taskId }, timeout(15000));
            return reply.cancelled === true;
          },
        };
        try { await refresh(); }
        catch { emit([{ type: 'notice', level: 'warning', text: 'Could not read background task status.' }]); }
      }
      pageMeta = state?.replayMeta;
      if (pageMeta?.turnActive && turnMethods.size) context.running(true);
      if (pageMeta) result.transcript = {
        hasOlder: () => !!pageMeta?.hasMore,
        async older() {
          const before = pageMeta.cursor;
          page = [];
          try {
            const reply = await request('session/load_earlier', { before }, timeout(30000));
            if (!reply.replayMeta || (reply.replayMeta.hasMore && (!reply.replayMeta.cursor || reply.replayMeta.cursor === before)))
              throw new Error('Invalid history cursor');
            const events = readPage(page, before);
            const newer = [...handles];
            handles.clear();
            for (const item of page) remember(item);
            for (const [id, value] of newer) handles.set(id, value);
            pageMeta = reply.replayMeta;
            return events;
          } finally { page = undefined; }
        },
      };
      if (flags.rewind && turnMethods.size && init.agentCapabilities.loadSession) {
        reload = context.reload;
        native.handles = handles;
        native.revise = async (messageId, newText) => {
          const method = messageId ? 'session/edit_user_message' : 'session/retry_turn';
          rewinding = true;
          try {
            const result = await request(method, messageId ? { messageId, newText } : {}, timeout(75000));
            if (!result.ok) throw new Error('Native change was not accepted');
          } catch (e) { rewinding = false; throw e; }
        };
      }
      return { ...result, native };
    },
  };
}

export function panels(native, { idle }) {
  const rows = [];
  if (native.usage) rows.push(panel('quota', 'Account usage', async () => {
    const stats = await native.usage();
    return { title: 'Account usage', components: Object.entries(stats).map(([provider, value]) => {
      const windows = value.windows ?? value.items;
      return text(provider, windows?.map(w => w.usagePercent != null ?
        (w.label ?? w.key) + ' · ' + w.usagePercent + '% used' : JSON.stringify(w)).join('\n') || value.kind);
    }) };
  }));
  if (native.pending) rows.push(panel('background', 'Pending background work', async () => {
    const result = await native.pending();
    const titles = new Map(result.tasks.map(t => [t.callId, t.title]));
    return { title: 'Pending work · ' + result.count, components: [{ type: 'table',
      columns: ['Call', 'Title'], rows: result.callIds.map(id => [id, titles.get(id) ?? '']) }] };
  }));
  if (native.revise) rows.push(panel('revise', 'Edit a saved prompt or retry the last turn', () => {
    const options = new Map([...native.handles].reverse().map(([id, value], i) => [i + 1 + ' · ' + value.slice(0, 90), id]));
    return { title: 'Revise conversation', state: options,
      components: options.size ? [select('message', 'Prompt', [...options.keys()])] : [],
      actions: [...(options.size ? [action('edit', 'Edit prompt')] : []), action('retry', 'Retry last turn', 'Replace the latest reply?')] };
  }, async ({ action: id, state, values }) => {
    if (!idle()) return done('Wait for the active turn to finish.');
    if (id === 'edit') {
      const mid = state.get(values.message);
      return { title: 'Edit prompt', state: mid, components: [input('prompt', 'Prompt', native.handles.get(mid))],
        actions: [action('submit', 'Submit', 'Replace this prompt and subsequent conversation? Workspace files stay as they are.')] };
    }
    await native.revise(id === 'submit' ? state : undefined, values.prompt);
    return done('Change accepted by the agent.');
  }));
  return rows;
}
