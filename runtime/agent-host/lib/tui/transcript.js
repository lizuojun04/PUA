import { noticeText } from './labels.js';
import { Metrics, toolName } from './metrics.js';
import { aboutOf } from '../agents/asks.js';
import { toolSummary } from './tool-summary.js';

const clock = new Intl.DateTimeFormat('en-US', { hour: 'numeric', minute: '2-digit', hour12: true });
function completion(duration, time) {
  const finish = Number.isFinite(time) ? ' • ' + clock.format(time) : '';
  if (duration == null) return 'Completed' + finish;
  const seconds = Math.floor(duration / 1000);
  const elapsed = [
    seconds >= 3600 && Math.floor(seconds / 3600) + 'h',
    seconds >= 60 && Math.floor(seconds / 60) % 60 + 'm',
    seconds % 60 + 's',
  ].filter(Boolean).join(' ');
  return 'Worked for ' + elapsed + finish;
}

export function textOf(e) {
  return (
    e.text ??
    (e.blocks ?? [])
      .filter((b) => b.type === 'text')
      .map((b) => b.text)
      .join('\n')
  );
}

// Codex also sends settings diagnostics under its generic "warning" key.
// Keep connection, sandbox, permission and retry notices in the conversation.
function startupDiagnostic({ key, text, level }) {
  if (level !== 'warning') return false;
  return (
    key === 'codex-drift' ||
    /^Codex is ignoring \d+ unrecognized configuration settings?\b/i.test(text) ||
    /^Claude (?:CLI|Agent SDK) \S+ (?:is not validated|differs from the validated|未经本版|与验证版本)/u.test(text)
  );
}

// The final canonical message replaces the streamed attempt in place.
export class Transcript {
  rows = [];
  attempts = new Map();
  tools = new Map();
  workers = new Map();
  pending = new Map();
  outbox = new Map();
  queued = [];
  metrics = new Metrics();
  notices = new Map();
  diagnostics = new Map();
  turnRow = 0;
  apply(frame) {
    const edits = new Map();
    const put = (kind, text, index = this.rows.length, extra = {}) => {
      this.rows[index] = { kind, text, ...extra };
      edits.set(index, this.rows[index]);
      return index;
    };
    for (const e of frame.events || []) {
      if (e.type === 'goal.change') this.goal = e.operation === 'clear' ? null : e.goal;
      if (e.type.startsWith('subagent.')) {
        const id = 'agent:' + (e.parentCallId || e.agentId);
        const prev = [...this.workers.values()].find((w) => w.agentId === e.agentId) || this.workers.get(id);
        if (prev) Object.assign(prev, e);
        else this.workers.set(id, { status: 'running', ...e });
      }
      if (e.type.startsWith('task.')) {
        const id = 'task:' + e.taskId;
        if (e.type === 'task.start') this.workers.set(id, { ...e, status: 'running' });
        const task = this.workers.get(id);
        if (task && e.type === 'task.update') Object.assign(task, e.patch);
        if (task && e.type === 'task.output') task.output = ((task.output || '') + e.text).slice(-65536);
        if (task && e.type === 'task.end') Object.assign(task, { status: e.status || 'completed', summary: e.summary });
      }
      if (e.type === 'tasks.snapshot') {
        for (const task of this.workers.values())
          if (task.taskId && !e.taskIds.includes(task.taskId) && task.status === 'running') task.status = 'completed';
      }
      if (e.parentCallId) continue;
      this.metrics.apply(e);
      const attempt = this.attempts.get(e.attemptId);
      switch (e.type) {
        case 'user.message':
          this.outbox.delete(e.id);
          if (!this.firstPrompt) this.firstPrompt = textOf(e).trim().replace(/\s+/g, ' ').slice(0, 80);
          put('user', textOf(e) + (e.images?.length ? '  [' + e.images.length + ' images]' : ''));
          break;
        case 'assistant.delta':
          if (e.delta?.kind === 'text') {
            const index = put('assistant', (this.rows[attempt]?.text || '') + e.delta.text, attempt);
            this.attempts.set(e.attemptId, index);
          }
          break;
        case 'assistant.message': {
          const text = textOf(e);
          if (text || attempt !== undefined) {
            const index = put('assistant', text, attempt);
            if (e.attemptId != null) this.attempts.set(e.attemptId, index);
          }
          break;
        }
        case 'assistant.attempt.end':
          if (attempt !== undefined && e.outcome && e.outcome !== 'committed') put('meta', '', attempt);
          break;
        case 'tool.call': {
          const detail = e.presentation?.command || aboutOf(e.argsJson) || e.presentation?.title;
          const name = toolName(e);
          const shell = e.presentation?.command || /^(?:bash|sh|shell|user_shell|shell_command|exec_command|run_command|run_shell_command|terminal)$/i.test(name);
          const summary = toolSummary(e, name, shell, detail);
          const index = put('tool', [e.name, detail].filter(Boolean).join('  '), this.tools.get(e.callId), {
            name, ...(shell && detail && { shell: true }), ...(summary.length && { summary }),
          });
          this.tools.set(e.callId, index);
          break;
        }
        case 'tool.output':
        case 'tool.result': {
          const i = this.tools.get(e.callId);
          if (i === undefined) break;
          const prev = this.rows[i];
          const body =
            e.type === 'tool.output' ? (prev.body || '') + e.text : e.presentation?.output || textOf(e) || prev.body;
          const summary = e.type === 'tool.result' && !prev.summary ? toolSummary(e, prev.name) : [];
          put('tool', prev.text, i, { ...prev, ...(summary.length && { summary }), body, done: e.type === 'tool.result', failed: !!e.isError });
          break;
        }
        case 'permission.request':
        case 'question.request':
          this.pending.set(e.request.requestId, e);
          break;
        case 'ask.request':
          this.pending.set(e.id ?? e.askId ?? e.requestId, e);
          break;
        case 'ask.settled':
        case 'permission.settled':
        case 'question.settled':
          this.pending.delete(e.requestId ?? e.askId ?? e.id);
          break;
        case 'session.ready':
          this.model = e.model;
          break;
        case 'notice':
          if (startupDiagnostic(e)) {
            // Older Hosts can still send the upstream name when reattaching.
            this.diagnostics.set(e.key || e.text, noticeText(e.text, e.key).replace(/dsh-tui/gi, 'PUA'));
            break;
          }
          if (e.text && ['warning', 'error'].includes(e.level)) {
            const index = put(e.level, noticeText(e.text, e.key), this.notices.get(e.key));
            if (e.key) this.notices.set(e.key, index);
          }
          break;
        case 'turn.start':
          this.turnRow = this.rows.length;
          this.notices.clear();
          this.finished = false;
          this.failed = false;
          break;
        case 'session.title':
          this.title = e.title;
          break;
        case 'model.changed':
          this.model = e.model;
          break;
        case 'rate-limit': {
          const window = e.info.windows.find(w => w.name === 'seven_day');
          if (window && Number.isFinite(window.utilization)) {
            this.weekly = {
              left: Math.max(0, Math.min(100, Math.round(100 - window.utilization * 100))),
              resetsAt: window.resetsAt,
            };
          }
          break;
        }
        case 'context.capacity':
          this.context = { ...this.context, max: e.contextWindow };
          break;
        case 'context.usage':
          this.context = { ...this.context, ...(e.usage ?? e) };
          break;
        case 'session.status':
          this.status = e.status;
          break;
        case 'turn.end': {
          this.pending.clear();
          for (const id of this.outbox.keys()) {
            if (!this.queued.some((item) => item.id === id)) this.outbox.delete(id);
          }
          this.finished = true;
          const reason = e.reason || {};
          const kind = reason.kind || e.outcome || 'completed';
          const stopped = ['interrupted', 'aborted', 'cancelled'].includes(kind);
          const success = ['completed', 'done', 'success'].includes(kind);
          const reply = this.rows.slice(this.turnRow).some((r) => r.kind === 'assistant' && r.text.trim());
          this.failed = !stopped && (!success || !reply);
          if (stopped) put('meta', 'Stopped');
          else if (!success) {
            const message =
              reason.message || reason.error?.message || reason.detail || reason.label || e.message || kind;
            put('error', (kind === 'blocked' ? 'Blocked · ' : 'Failed · ') + noticeText(message));
          } else if (!reply) put('warning', 'Turn ended without an assistant reply');
          else put('completion', completion(this.metrics.lastDuration, e.time));
          break;
        }
        case 'error':
          put('error', noticeText(e.message || e.error?.message || 'Agent error'));
          break;
        case 'pending.changed':
          this.queued = e.items || [];
          for (const id of [...(e.claimed || []), ...(e.dropped || [])]) this.outbox.delete(id);
          break;
      }
    }
    Object.assign(this, { activeTurn: frame.activeTurn, instanceId: frame.instanceId, cost: frame.cost });
    if (frame.status) this.status = frame.status;
    if (frame.model) this.model = frame.model;
    if (frame.title) this.title = frame.title;
    return [...edits];
  }
  reply(prompt) {
    const answer = row => row.kind === 'assistant' && row.text.trim();
    if (prompt === undefined) return this.rows.findLast(answer)?.text;
    if (this.rows[prompt]?.kind !== 'user') return;
    let text;
    for (let i = prompt + 1; i < this.rows.length && this.rows[i].kind !== 'user'; i++) {
      if (answer(this.rows[i])) text = this.rows[i].text;
    }
    return text;
  }
  messages() {
    return this.rows
      .filter((r) => r.text.trim() && ['user', 'assistant'].includes(r.kind))
      .map((r) => ({ role: r.kind, text: r.text }));
  }
  markdown() {
    return this.messages()
      .map((m) => '## ' + (m.role === 'user' ? 'You' : 'Assistant') + '\n\n' + m.text)
      .join('\n\n');
  }
}
