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

const goalKey = goal => JSON.stringify([goal.id, goal.objective]);

export class Transcript {
  goals = new Map();
  nativeRows = new Map();
  compactions = new Map();
  commandRows = new Map();
  rows = [];
  attempts = new Map();
  thoughts = new Map();
  tools = new Map();
  workers = new Map();
  lanes = new Map();
  relays = new Map();
  pictures = new Map();
  compacted = undefined;
  pending = new Map();
  outbox = new Map();
  queued = [];
  metrics = new Metrics();
  notices = new Map();
  diagnostics = new Map();
  turnRow = 0;

  rememberImage(image, event) {
    this.pictures.set(image.id, event.imageTime ? { ...image, time: event.imageTime } : image);
  }

  get activity() {
    const a = this.hostActivity;
    if (a?.kind === 'compaction' || this.compaction !== undefined) return 'Compacting context';
    if (a?.kind === 'tool') {
      const elapsed = a.elapsedMs == null ? '' : Math.floor(a.elapsedMs / 1000) + 's';
      return ['Running ' + (this.metrics.tools.get(a.callId) || a.name), elapsed, a.message].filter(Boolean).join(' · ');
    }
    if (a?.kind === 'thinking') return 'Thinking';
    if (a?.kind === 'writing') return 'Generating';
    if (a?.kind === 'planning') return 'Updating plan';
    if (a?.kind === 'subagent') return 'Running subagent';
    if (this.thinking !== undefined) return 'Thinking';
    if (this.generating !== undefined) return 'Generating';
    const tool = this.metrics.tools.values().next().value;
    if (tool) return 'Running ' + tool;
  }
  apply(frame) {
    const edits = new Map();
    const put = (kind, text, index = this.rows.length, extra = {}) => {
      this.rows[index] = { kind, text, ...extra };
      edits.set(index, this.rows[index]);
      return index;
    };
    const append = (index, chunk) => {
      const row = this.rows[index];
      const update = { ...row, text: row.text + chunk };
      this.rows[index] = update;
      const change = edits.get(index);
      edits.set(index, change?.kind ? update : { append: (change?.append || '') + chunk });
      return index;
    };
    const finishThought = (time, failed = false) => {
      if (this.thinking === undefined) return;
      const { text, since } = this.rows[this.thinking];
      const duration = time >= since ? time - since : undefined;
      put('thinking', text, this.thinking, { done: true, failed, duration });
      this.thinking = undefined;
    };
    for (const e of frame.events || []) {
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
      if (e.parentCallId && !/^(permission|question|ask)\.(request|settled)$/.test(e.type)) {
        if (!e.type.startsWith('subagent.')) {
          const { parentCallId, ...event } = e;
          if (!this.lanes.has(parentCallId)) this.lanes.set(parentCallId, new Transcript());
          const lane = this.lanes.get(parentCallId);
          lane.apply({ events: [event] });
          for (const [id, image] of lane.pictures) this.pictures.set(id, image);
        }
        continue;
      }
      let attachments;
      if ((e.type === 'tool.result' || e.type === 'assistant.message') && e.images?.length) {
        for (const image of e.images) this.rememberImage(image, e);
        if (e.type === 'tool.result' && this.tools.has(e.callId)) {
          const names = new Map(e.images.map(image => [image.id, image.name || image.id]));
          attachments = {
            imageRefs: [...names.keys()],
            imageLabel: (names.size === 1 ? 'Image' : 'Images') + ' · ' + [...names.values()].join(', ') + ' · /images to preview',
          };
        } else {
          for (const image of e.images) put('meta', 'Image · ' + (image.name || image.id) + ' · /images to preview');
        }
      }
      this.metrics.apply(e);
      const attempt = this.attempts.get(e.attemptId);
      const thought = this.thoughts.get(e.attemptId);
      switch (e.type) {
        case 'session.reset': {
          const { model, title, status, weekly, metrics } = this;
          for (const key of Object.keys(this)) delete this[key];
          Object.assign(this, new Transcript(), { model, title, status, weekly });
          for (const key of ['version', 'mode', 'effort']) this.metrics[key] = metrics[key];
          if (e.historyInstance) this.cursor = 0;
          edits.clear();
          break;
        }
        case 'goal.message':
        case 'goal.change': {
          const clear = e.operation === 'clear';
          const goal = clear ? this.goal : e.goal;
          if (e.type === 'goal.change') this.goal = clear ? null : goal;
          if (!goal?.objective) break;
          const key = goalKey(goal);
          const index = this.goals.get(key);
          if (index == null && (clear || e.historical)) break;
          const phase = clear ? 'cleared' : goal.phase;
          if (index == null || this.rows[index].progress !== phase) {
            this.goals.set(key, put('goal', goal.objective, index, { progress: phase }));
          }
          break;
        }
        case 'command.started':
          this.commandRows.set(e.id, {
            index: put('meta', '/' + e.name + ' …'), local: this.outbox.delete(e.id),
          });
          break;
        case 'command.result': {
          const pending = this.commandRows.get(e.id);
          const index = put(e.error ? 'error' : 'command', '/' + e.name + '\n\n' + e.text, pending?.index);
          if (pending?.local || this.outbox.delete(e.id)) edits.set(index, { ...this.rows[index], reveal: true });
          this.commandRows.delete(e.id);
          break;
        }
        case 'compaction.start': {
          finishThought(e.time);
          this.compaction = put('meta', 'Compacting context', e.compactionId ? this.compactions.get(e.compactionId) : this.compaction);
          if (e.compactionId) this.compactions.set(e.compactionId, this.compaction);
          break;
        }
        case 'compaction.end': {
          const ok = e.ok !== false;
          const tokens = e.preTokens != null && e.postTokens != null ? ' · ' + e.preTokens + ' → ' + e.postTokens + ' tokens' : '';
          const label = e.status === 'cancelled' ? 'Compaction cancelled' : ok ? 'Context compacted' + tokens : 'Compaction failed' + (e.error ? ' · ' + e.error : '');
          const index = put(ok ? 'completion' : 'error', label + (e.compactionId && e.summary ? '\n' + e.summary : ''),
            e.compactionId ? this.compactions.get(e.compactionId) : this.compaction);
          if (e.compactionId) this.compactions.set(e.compactionId, index);
          if (index === this.compaction) this.compaction = undefined;
          this.compacted = ok;
          break;
        }
        case 'todo.write': {
          const key = e.identified ? 'identifiedPlan' : 'plan';
          if (e.items.length) this[key] = put('plan', '', this[key], { items: e.items });
          else {
            this.removeRow(this[key]);
            this[key] = undefined;
          }
          break;
        }
        case 'agent.message': {
          const msg = e.message;
          const prev = this.relays.get(msg.messageId);
          const text = msg.text || msg.replace ? [msg.from || 'Agent', '→', msg.to, '·', msg.text].join(' ') : prev?.text || msg.messageId;
          const index = put('meta', text + ' · ' + msg.state, prev?.index);
          this.relays.set(msg.messageId, { index, text });
          break;
        }
        case 'native.message':
        case 'user.message': {
          if (e.type === 'native.message' || e.source === 'injected') {
            if (this.generating === attempt) this.generating = undefined;
            if (this.thinking === thought) finishThought(e.time);
            const name = e.label || 'Injected';
            const id = e.nativeId && JSON.stringify([e.nativeKind, e.nativeId]);
            const at = id ? this.nativeRows.get(id) : attempt;
            if (e.removed) {
              this.removeRow(at);
              this.nativeRows.delete(id);
              break;
            }
            const index = put('native', textOf(e), at, { name, source: e.nativeKind || e.source, progress: e.phase });
            if (id) this.nativeRows.set(id, index);
            if (e.attemptId != null) this.attempts.set(e.attemptId, index);
            break;
          }
          if (e.source === 'command-output') {
            put('command', (e.label || '') + '\n\n' + textOf(e));
            break;
          }
          const pending = this.outbox.get(e.id);
          this.outbox.delete(e.id);
          const text = pending?.imageMarks ? pending.text : textOf(e);
          if (!this.firstPrompt) this.firstPrompt = text.trim().replace(/\s+/g, ' ').slice(0, 80);
          const imageMarks = pending?.imageMarks ?? e.imageMarks ?? e.images?.map((_, i) => [Buffer.byteLength(text), i + 1]);
          const refs = e.images?.map(image => image.id);
          const attached = refs?.length && refs.every(Boolean);
          if (attached) for (const image of e.images) this.rememberImage(image, e);
          put('user', text, undefined, {
            ...(imageMarks?.length ? { imageMarks } : {}),
            ...(attached ? { imageRefs: refs } : {}),
            ...(e.source && e.source !== 'user' ? { source: e.source } : {}),
          });
          break;
        }
        case 'assistant.delta':
          if (!e.delta?.text) break;
          if (e.delta.kind === 'reasoning') {
            if (thought !== undefined && this.thinking === thought) {
              append(thought, e.delta.text);
              break;
            }
            if (!e.delta.text.trim()) break;
            finishThought(e.time);
            this.generating = undefined;
            this.thinking = put('thinking', e.delta.text, undefined, { since: e.time ?? Date.now() });
            this.thoughts.set(e.attemptId, this.thinking);
          } else if (e.delta.kind === 'text') {
            finishThought(e.time);
            const index = attempt === undefined ? put('assistant', e.delta.text) : append(attempt, e.delta.text);
            this.attempts.set(e.attemptId, index);
            this.generating = index;
          }
          break;
        case 'assistant.message': {
          if (this.thinking === thought) finishThought(e.time, !!e.interrupted);
          if (this.generating === attempt) this.generating = undefined;
          const reasoning = e.blocks?.filter(b => b.type === 'reasoning').map(b => b.text).join('\n');
          if (reasoning?.trim() && (thought !== undefined || attempt === undefined)) {
            const index = put('thinking', reasoning, thought, {
              done: true, failed: !!e.interrupted, duration: this.rows[thought]?.duration,
            });
            if (e.attemptId != null) this.thoughts.set(e.attemptId, index);
          }
          const text = textOf(e);
          if (text || attempt !== undefined) {
            const index = put('assistant', text, attempt);
            if (text.trim() && !e.interrupted && e.phase !== 'commentary') {
              if (this.finished === false) this.finalReply = { index, id: e.attemptId };
              else this.rows[index].attemptId = e.attemptId;
            }
            if (e.attemptId != null) this.attempts.set(e.attemptId, index);
          }
          break;
        }
        case 'assistant.attempt.end': {
          const discarded = e.outcome && e.outcome !== 'committed';
          if (this.thinking === thought) finishThought(e.time, discarded);
          if (this.generating === attempt) this.generating = undefined;
          if (discarded) {
            if (attempt !== undefined) put('meta', '', attempt);
            if (thought !== undefined) put('meta', '', thought);
            this.thoughts.delete(e.attemptId);
            this.attempts.delete(e.attemptId);
          }
          break;
        }
        case 'tool.call': {
          finishThought(e.time);
          this.generating = undefined;
          const detail = e.presentation?.command || aboutOf(e.argsJson) || e.presentation?.title;
          const name = toolName(e);
          const shell = e.presentation?.command || /^(?:bash|sh|shell|user_shell|shell_command|exec_command|run_command|run_shell_command|terminal)$/i.test(name);
          const summary = toolSummary(e, name, shell, detail);
          const index = put('tool', [e.name, detail].filter(Boolean).join('  '), this.tools.get(e.callId), {
            ...(e.detailRef && { detailRef: e.detailRef, callId: e.callId }),
            name, ...(shell && detail && { shell: true }), ...(summary.length && { summary }),
          });
          this.tools.set(e.callId, index);
          break;
        }
        case 'tool.progress': {
          const index = this.tools.get(e.callId);
          if (index === undefined) break;
          const row = this.rows[index];
          const progress = [e.elapsedMs == null ? '' : Math.floor(e.elapsedMs / 1000) + 's', e.message].filter(Boolean).join(' · ');
          put('tool', row.text, index, { ...row, progress });
          break;
        }
        case 'tool.output':
        case 'tool.result': {
          const i = this.tools.get(e.callId);
          if (i === undefined) break;
          const prev = this.rows[i];
          const body =
            e.type === 'tool.output' ? (e.replace ? '' : prev.body || '') + e.text : e.presentation?.output || textOf(e) || prev.body;
          const summary = e.type === 'tool.result' && !prev.summary ? toolSummary(e, prev.name) : [];
          put('tool', prev.text, i, { ...prev, ...attachments, ...(summary.length && { summary }), body, done: e.type === 'tool.result', failed: !!e.isError });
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
          if (e.title) this.title = e.title;
          this.model = e.model;
          break;
        case 'notice':
          if (e.diagnostic) {
            this.diagnostics.set(e.key || e.text, e.text);
            break;
          }
          if (e.hook) {
            const failed = ['failed', 'blocked'].includes(e.hook.status);
            const index = put(failed ? 'warning' : 'meta', e.text, this.notices.get(e.key));
            this.notices.set(e.key, index);
          } else if (e.text) {
            const kind = ['warning', 'error'].includes(e.level) ? e.level : 'meta';
            const index = put(kind, e.text, this.notices.get(e.key));
            if (e.key) this.notices.set(e.key, index);
          }
          break;
        case 'turn.start':
          finishThought(e.time, true);
          this.generating = undefined;
          this.thoughts.clear();
          this.attempts.clear();
          this.turnRow = this.rows.length;
          this.compacted = undefined;
          this.plan = undefined;
          this.notices.clear();
          this.finalReply = undefined;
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
          if (this.plan !== undefined && this.rows[this.plan].items.some(item => item.status === 'in_progress')) {
            put('plan', '', this.plan, { items: this.rows[this.plan].items, done: true });
          }
          for (const [id, request] of this.pending) if (!request.parentCallId) this.pending.delete(id);
          for (const id of this.outbox.keys()) {
            if (!this.queued.some((item) => item.id === id)) this.outbox.delete(id);
          }
          this.finished = true;
          const reason = e.reason || {};
          const kind = reason.kind || e.outcome || 'completed';
          const stopped = ['interrupted', 'aborted', 'cancelled'].includes(kind);
          const success = ['completed', 'done', 'success'].includes(kind);
          if (success && this.finalReply) {
            const { index, id } = this.finalReply;
            if (this.rows[index]?.kind === 'assistant') this.rows[index].attemptId = id;
          }
          this.finalReply = undefined;
          finishThought(e.time, !success);
          this.generating = undefined;
          if (this.compaction !== undefined) {
            put('meta', 'Compaction stopped', this.compaction);
            this.compaction = undefined;
          }
          const reply = this.rows.slice(this.turnRow).some((r) => r.kind === 'assistant' && r.text.trim());
          this.failed = !stopped && (!success || (!reply && !this.compacted));
          if (stopped) put('meta', 'Stopped');
          else if (!success) {
            const message =
              reason.message || reason.error?.message || reason.detail || reason.label || e.message || kind;
            put('error', (kind === 'blocked' ? 'Blocked · ' : 'Failed · ') + message);
          } else if (!reply && this.compacted === false) break;
          else if (!reply && !this.compacted) put('warning', 'Turn ended without an assistant reply');
          else put('completion', completion(this.metrics.lastDuration, e.time));
          break;
        }
        case 'error':
          put('error', e.message || e.error?.message || 'Agent error');
          break;
        case 'pending.changed':
          this.queued = e.items || [];
          for (const id of [...(e.claimed || []), ...(e.dropped || []), ...(e.discarded || [])]) this.outbox.delete(id);
          break;
      }
    }
    this.hostActivity = frame.activity;
    Object.assign(this, { activeTurn: frame.activeTurn, instanceId: frame.instanceId, cost: frame.cost });
    if (frame.status) this.status = frame.status;
    if (frame.model) this.model = frame.model;
    if (frame.title) this.title = frame.title;
    return [...edits];
  }
  removeRow(index) {
    if (index === undefined) return;
    this.rows = this.rows.toSpliced(index, 1);
    this.shiftRows(index + 1, -1);
  }
  shiftRows(start, n) {
    for (const map of [this.tools, this.attempts, this.thoughts, this.notices, this.goals, this.nativeRows, this.compactions]) {
      for (const [key, index] of map) if (index >= start) map.set(key, index + n);
    }
    for (const record of [...this.commandRows.values(), ...this.relays.values(), this.finalReply]) {
      if (record?.index >= start) record.index += n;
    }
    for (const key of ['turnRow', 'plan', 'identifiedPlan', 'thinking', 'generating', 'compaction']) {
      if (this[key] >= start) this[key] += n;
    }
  }
  prepend(events) {
    const page = new Transcript();
    page.apply({ events: events.filter(e => !e.goal || !this.goals.has(goalKey(e.goal))) });
    const n = page.rows.length;
    if (!n) return [];
    this.shiftRows(0, n);
    for (const [key, index] of page.goals) {
      this.goals.set(key, index);
      if (this.goal && key === goalKey(this.goal)) page.rows[index].progress = this.goal.phase;
      else if (page.rows[index].progress === 'active') page.rows[index].progress = 'previous';
    }
    this.pictures = new Map([...page.pictures, ...this.pictures]);
    this.rows = page.rows.concat(this.rows);
    return page.rows;
  }
  reply(prompt) {
    return this.replyRow(prompt)?.text;
  }
  replyRow(prompt) {
    const answer = row => row.kind === 'assistant' && row.text.trim();
    if (prompt === undefined) return this.rows.findLast(answer);
    if (!['user', 'goal'].includes(this.rows[prompt]?.kind)) return;
    let text;
    for (let i = prompt + 1; i < this.rows.length && !['user', 'goal'].includes(this.rows[i].kind); i++) {
      if (answer(this.rows[i])) text = this.rows[i];
    }
    return text;
  }
  messages() {
    return this.rows
      .filter((r) => r.text.trim() && ['user', 'goal', 'assistant', 'native'].includes(r.kind))
      .map((r) => ({ role: r.kind, text: r.text, ...(r.kind === 'native' && { label: r.name }) }));
  }
  markdown(query) {
    return this.messages()
      .filter(m => !query || m.text.toLowerCase().includes(query))
      .map((m) => '## ' + (m.role === 'user' ? 'You' : m.role === 'goal' ? 'Goal' : m.role === 'native' ? m.label : 'Assistant') + '\n\n' + m.text)
      .join('\n\n');
  }
}
