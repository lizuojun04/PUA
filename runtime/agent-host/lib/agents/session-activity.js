export class SessionActivity {
  tools = new Map();
  requests = new Map();
  tasks = new Set();

  get current() {
    if (this.requests.size) return { kind: this.requests.values().next().value };
    if (this.compacting) return { kind: 'compaction' };
    if (this.tools.size) return this.tools.values().next().value;
    if (this.phase) return { kind: this.phase };
    if (this.tasks.size) return { kind: 'subagent' };
    if (this.running) return { kind: 'working' };
  }

  apply(e) {
    if (e.type === 'subagent.start') this.tasks.add(e.agentId);
    if (e.type === 'subagent.end') this.tasks.delete(e.agentId);
    switch (e.type) {
      case 'permission.request':
      case 'question.request':
      case 'ask.request':
        this.requests.set(e.request?.requestId ?? e.requestId ?? e.askId ?? e.id,
          e.type === 'permission.request' ? 'approval' : 'question');
        return;
      case 'permission.settled':
      case 'question.settled':
      case 'ask.settled':
        this.requests.delete(e.requestId ?? e.askId ?? e.id);
        return;
    }
    if (e.parentCallId) return;
    switch (e.type) {
      case 'session.status':
        if (e.status !== 'idle' && e.status !== 'disposed') break;
        this.reset();
        break;
      case 'session.reset':
      case 'turn.end':
        this.reset();
        break;
      case 'turn.start':
        this.reset();
        this.running = true;
        break;
      case 'compaction.start':
      case 'compaction.end':
        this.compacting = e.type === 'compaction.start';
        this.phase = undefined;
        break;
      case 'assistant.delta':
        this.phase = e.delta?.kind === 'reasoning' ? 'thinking' : 'writing';
        break;
      case 'assistant.attempt.end':
      case 'assistant.message':
        this.phase = undefined;
        break;
      case 'todo.write':
        this.phase = 'planning';
        break;
      case 'tool.call':
        this.phase = undefined;
        this.tools.set(e.callId, { kind: 'tool', callId: e.callId, name: e.name });
        break;
      case 'tool.progress': {
        const tool = this.tools.get(e.callId);
        if (tool) this.tools.set(e.callId, { ...tool, elapsedMs: e.elapsedMs, message: e.message });
        break;
      }
      case 'tool.result':
        this.tools.delete(e.callId);
        break;
    }
  }

  reset() {
    this.running = this.compacting = false;
    this.phase = undefined;
    this.tools.clear();
    this.requests.clear();
    this.tasks.clear();
  }
}
