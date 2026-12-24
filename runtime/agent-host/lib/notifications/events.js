import { cleanAgentDiagnostic } from '../agents/diagnostics.js';
import { homedir } from 'node:os';
import { randomUUID } from 'node:crypto';

function workspace(path) {
  const home = homedir();
  return path === home || path?.startsWith(home + '/') ? '~' + path.slice(home.length) : path;
}

const operations = { install: 'Installation', version: 'Version install', update: 'Update',
  reload: 'Reload', uninstall: 'Uninstall', login: 'Sign-in' };
const labels = { codex: 'Codex', claude: 'Claude', 'acp:agy': 'Antigravity', 'acp:dsh': 'DSH', 'acp:kimi': 'Kimi Code' };

export class NotificationEvents {
  sessions = new Map();
  usage = new Map();
  versions = new Map();
  constructor(send) { this.send = send; }

  signIn(id, job) {
    if (job.logout) return;
    job.token = randomUUID();
    this.send({ group: 'auth', event: 'Sign-in required', attention: true, token: job.token, agent: labels[id] || id });
  }

  maintenance(backend, job, promise) {
    const action = operations[job.kind];
    if (!action || job.logout) return;
    const start = Date.now();
    const finish = ok => {
      if (job.token) this.send({ close: job.token });
      if (job.cancelled) return;
      if (job.failed) ok = false;
      const info = this.versions.get(backend.id);
      const version = job.version || (job.kind === 'update' && info?.latest);
      this.send({ group: job.kind === 'login' ? 'auth' : 'maintenance',
        event: action + (ok ? ' completed' : ' failed'), error: !ok,
        agent: backend.descriptor?.label || labels[backend.id] || backend.id,
        title: version && [info?.current, version].filter(Boolean).join(' → '),
        duration: Date.now() - start });
    };
    promise.then(result => finish(result?.ok !== false), () => finish(false));
  }

  update(row, info) {
    const previous = this.versions.get(row.id);
    if (!info) return;
    this.versions.set(row.id, info);
    if (info.available && info.latest !== previous?.latest)
      this.send({ group: 'updates', event: 'Update available', agent: row.label,
        title: [info.current, info.latest].filter(Boolean).join(' → ') });
  }

  quota(agent, id, name, left, resetsAt, group = '') {
    if (!Number.isFinite(left)) return;
    const key = JSON.stringify([id, name, group]);
    const previous = this.usage.get(key);
    const weekly = ['weekly', 'seven_day'].includes(name);
    const label = weekly ? 'Weekly' : 'Short window';
    const thresholds = weekly ? [0, 5, 10, 20] : [0, 5, 10];
    const threshold = thresholds.find(t => left <= t);
    const reset = previous && left > previous.left && (previous.resetsAt <= Date.now() ||
      (resetsAt && previous.resetsAt && resetsAt > previous.resetsAt));
    this.usage.set(key, { left, resetsAt, threshold });
    if (reset && previous.threshold != null)
      this.send({ group: 'usage', event: label + ' quota reset', agent, title: group });
    if (threshold != null && (reset || threshold < (previous?.threshold ?? Infinity)))
      this.send({ group: 'usage', event: label + (threshold ? ' · ' + left + '% left' : ' quota exhausted'),
        agent, title: group, attention: !threshold });
  }

  blocked(live) {
    this.send({ group: 'failure', event: 'Queue blocked', attention: true, agent: live.label,
      key: live.key, title: live.title, cwd: workspace(live.session.cwd) });
  }

  receive(live, events) {
    let state = this.sessions.get(live);
    if (!state) {
      state = { pending: new Map(), tasks: new Set() };
      this.sessions.set(live, state);
    }
    const emit = (group, event, options) => this.send({ group, event, agent: live.label,
      key: live.key, title: live.title, cwd: workspace(live.session.cwd), ...options });
    const settle = id => {
      const token = state.pending.get(id);
      if (token) this.send({ close: token });
      state.pending.delete(id);
    };
    const stop = () => {
      clearTimeout(state.stall);
      clearTimeout(state.retry);
      state.retry = state.stall = undefined;
    };
    const arm = () => {
      clearTimeout(state.stall);
      if (!state.running || state.pending.size || state.compact || state.retry || state.warned ||
          live.activity.current?.kind === 'tool') return;
      state.stall = setTimeout(() => {
        state.warned = true;
        emit('stall', 'Agent unresponsive', { error: true });
      }, 120000).unref();
    };
    const issue = (group, event, options) => {
      if (state.issue === event) return;
      state.issue = event;
      emit(group, event, options);
    };
    for (const e of events) {
      if (e.replay) continue;
      const id = e.request?.requestId ?? e.requestId ?? e.askId ?? e.id;
      if (['permission.request', 'question.request', 'ask.request'].includes(e.type)) {
        if (state.pending.has(id) || e.autoGranted || e.request?.autoGranted) continue;
        stop();
        const token = randomUUID();
        state.pending.set(id, token);
        const question = e.request?.questions?.[0];
        const plan = question?.intent?.kind === 'plan-review';
        const auth = question?.purpose === 'auth' || question?.link;
        const approval = e.type === 'permission.request' || plan;
        const event = auth ? 'Authorization required' : plan ? 'Review plan' : approval ? 'Approval required' : 'Queued question';
        emit(auth ? 'auth' : approval ? 'approval' : 'question', event, { attention: true, token,
          preview: !auth && !approval && !question?.secret && typeof question?.question === 'string'
            ? cleanAgentDiagnostic(question.question).slice(0, 180) : undefined });
        continue;
      }
      if (['permission.settled', 'question.settled', 'ask.settled'].includes(e.type)) {
        settle(id);
        arm();
        continue;
      }
      if (e.parentCallId) continue;
      switch (e.type) {
        case 'turn.start':
          stop();
          state.running = true;
          state.background = e.origin === 'notification';
          state.start = e.time ?? Date.now();
          state.turn = e.turn;
          state.issue = state.warned = state.manual = state.compact = false;
          arm();
          break;
        case 'compaction.start':
          stop();
          state.compact = true;
          state.manual = e.trigger === 'manual';
          break;
        case 'compaction.end':
          state.compact = false;
          if (e.ok === false) issue('failure', 'Compaction failed', { error: true });
          else if (state.manual) emit('complete', 'Compaction completed');
          arm();
          break;
        case 'turn.end': {
          if (state.turn != null && e.turn != null && e.turn !== state.turn) break;
          stop();
          for (const request of state.pending.keys()) settle(request);
          if (!state.running) break;
          state.running = false;
          const kind = e.reason?.kind ?? e.outcome ?? 'completed';
          const duration = Math.max(0, (e.time ?? Date.now()) - state.start);
          if (['interrupted', 'aborted', 'cancelled'].includes(kind) || state.background) break;
          if (!['completed', 'done', 'success'].includes(kind)) {
            if (!state.issue) issue('failure', 'Turn failed', { error: true, duration });
          } else if (!state.manual && !state.issue && !live.queue.length && !live.nativePending) {
            queueMicrotask(() => {
              if (!state.running && !state.pending.size && !state.issue && this.sessions.has(live))
                emit('complete', 'Turn completed', { duration });
            });
          }
          break;
        }
        case 'pending.changed':
          if (e.dropped?.length) issue('failure', 'Queue blocked', { attention: true });
          break;
        case 'task.start':
          if (e.kind !== 'agent') state.tasks.add(e.taskId);
          break;
        case 'task.end':
          if (state.tasks.delete(e.taskId) && !['stopped', 'cancelled'].includes(e.status)) {
            const error = e.status === 'failed';
            emit('tasks', error ? 'Background task failed' : 'Background task completed', { error });
          }
          break;
        case 'rate-limit':
          if (live.backendId === 'acp:agy') break;
          for (const w of e.info.windows)
            this.quota(live.label, live.backendId, w.name, Math.round((1 - w.utilization) * 100), w.resetsAt);
          break;
        case 'context.usage': {
          const { used, max = live.contextUsage?.max } = e.usage ?? e;
          if (!(max > 0)) break;
          const left = Math.max(0, Math.round(100 - used * 100 / max));
          const threshold = [5, 10].find(t => left <= t);
          if (threshold < (state.context ?? Infinity)) emit('context', 'Context · ' + left + '% left');
          state.context = threshold;
          break;
        }
        case 'error':
          if (!state.issue) issue('failure', 'Agent error', { error: true });
          break;
        case 'notice':
          if (e.key === 'codex-hint:auth' || e.key === 'auth-status')
            issue('auth', 'Sign-in required', { attention: true });
          else if (e.key === 'codex-hint:limit' || (e.key === 'rate-limit' && e.level === 'error'))
            issue('usage', 'Quota exhausted', { attention: true });
          else if (e.key?.startsWith('mcp:') && e.level !== 'info')
            issue('failure', 'MCP server failed', { error: true });
          else if (e.key?.startsWith('elicit-url:')) {
            if (!state.pending.has(e.key)) {
              const token = randomUUID();
              state.pending.set(e.key, token);
              emit('approval', 'MCP authorization required', { token, attention: true });
            } else settle(e.key);
          } else if (e.key === 'codex-connection' && e.level === 'error')
            issue('failure', 'Agent disconnected', { error: true });
          else if (e.key?.startsWith('retry:') || e.key === 'codex-connection') {
            if (e.level === 'info') { stop(); arm(); }
            else {
              clearTimeout(state.stall);
              state.retry ??= setTimeout(() => emit('stall', 'Still reconnecting', { error: true }), 60000).unref();
            }
          }
          break;
        case 'assistant.delta':
        case 'assistant.message':
        case 'tool.call':
        case 'tool.result':
        case 'tool.progress':
          if (state.retry) stop();
          if (state.stall && e.type === 'assistant.delta') state.stall.refresh();
          else arm();
          break;
      }
    }
  }

  end(live, reason) {
    const state = this.sessions.get(live);
    if (!state) return;
    this.sessions.delete(live);
    clearTimeout(state.stall);
    clearTimeout(state.retry);
    for (const token of state.pending.values()) this.send({ close: token });
    if (state.running && reason === 'ended' && !state.issue)
      this.send({ group: 'failure', event: 'Agent stopped unexpectedly', error: true, key: live.key,
        agent: live.label, title: live.title, cwd: workspace(live.session.cwd) });
  }
}
