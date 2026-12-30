export class SessionActivity {
  tools = new Map();
  requests = new Map();
  childRequests = new Set();
  tasks = new Set();
  agents = new Map();

  get background() {
    return !!this.outstanding || this.tasks.size > 0 || [...this.agents.values()].some(background => background !== false);
  }

  get current() {
    if (this.requests.size) return { kind: this.requests.values().next().value };
    if (this.compacting) return { kind: 'compaction' };
    if (this.tools.size) return this.tools.values().next().value;
    if (this.phase) return { kind: this.phase };
    if (this.agents.size) return { kind: 'subagent' };
    if (this.tasks.size || this.outstanding) return { kind: 'working' };
    if (this.running) return { kind: 'working' };
  }

  apply(e) {
    switch (e.type) {
      case 'subagent.start':
        if (e.status && !['running', 'requires_action'].includes(e.status)) {
          this.agents.delete(e.agentId);
          return;
        }
        this.agents.set(e.agentId, e.background);
        return;
      case 'subagent.end':
        this.agents.delete(e.agentId);
        this.tasks.delete(e.agentId);
        return;
      case 'task.start':
        if (e.background !== false) this.tasks.add(e.taskId);
        return;
      case 'task.update':
        if (['completed','failed','stopped','cancelled'].includes(e.patch?.status)) this.tasks.delete(e.taskId);
        return;
      case 'task.end':
        this.tasks.delete(e.taskId);
        return;
      case 'background.count':
        this.outstanding = e.count;
        return;
      case 'tasks.snapshot':
        this.tasks = new Set(e.taskIds);
        return;
      case 'permission.request':
      case 'question.request':
      case 'ask.request': {
        const id = e.request?.requestId ?? e.requestId ?? e.askId ?? e.id;
        if (e.parentCallId) this.childRequests.add(id);
        this.requests.set(id,
          e.type === 'permission.request' ? 'approval' : 'question');
        return;
      }
      case 'permission.settled':
      case 'question.settled':
      case 'ask.settled':
        this.requests.delete(e.requestId ?? e.askId ?? e.id);
        this.childRequests.delete(e.requestId ?? e.askId ?? e.id);
        return;
    }
    if (e.parentCallId) return;
    switch (e.type) {
      case 'session.status':
        if (e.status !== 'idle' && e.status !== 'disposed') break;
        this.reset(e.status === 'disposed');
        break;
      case 'session.reset':
        this.reset(true);
        break;
      case 'turn.end':
        for (const [id, background] of this.agents) {
          if (background === false || (background == null && e.reason?.kind === 'interrupted')) this.agents.delete(id);
        }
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
        this.phase = e.items?.length ? 'planning' : undefined;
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

  reset(all = false) {
    this.running = this.compacting = false;
    this.phase = undefined;
    this.tools.clear();
    if (all) this.childRequests.clear();
    for (const id of this.requests.keys()) if (!this.childRequests.has(id)) this.requests.delete(id);
    if (all) {
      this.agents.clear();
      this.outstanding = 0;
      this.tasks.clear();
    }
  }
}
