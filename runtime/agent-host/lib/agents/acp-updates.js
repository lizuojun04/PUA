const blockText = block => block?.text ?? block?.resource?.text ?? block?.uri ?? '';
const contents = blocks => (blocks ?? []).map(blockText).join('');
const warning = text => ({ type: 'notice', level: 'warning', text });

class SessionUpdates {
  plans = new Map();
  messages = new Map();
  compactions = new Map();

  constructor(translator) { this.translator = translator; }

  read(update) {
    if (update.sessionUpdate === 'user_message_chunk') return this.translator.update(update);
    return [...this.translator.flushUser(), ...this.translate(update)];
  }

  translate(update) {
    switch (update.sessionUpdate) {
      case 'notice':
        return [{ type: 'notice', level: update.severity, text: [update.title, update.description].filter(Boolean).join('\n') }];
      case 'plan_update':
      case 'plan_removed':
        return this.plan(update);
      case 'session_message':
      case 'session_message_chunk':
        return this.message(update);
      case 'compaction_update':
      case 'compaction_summary_chunk':
        return this.compaction(update);
      default: return this.translator.update(update);
    }
  }

  plan(update) {
    const { plan } = update;
    const id = plan?.planId ?? update.planId;
    if (!id) return [];
    const previous = this.plans.get(id);
    const events = [];
    if (update.sessionUpdate === 'plan_removed') {
      if (!previous) return [];
      this.plans.delete(id);
    } else if (plan?.type === 'items') {
      const [todo] = this.translator.update({ sessionUpdate: 'plan', entries: plan.entries });
      if (!todo) return [];
      this.plans.set(id, { items: todo.items });
    } else if (plan?.type === 'markdown' && typeof plan.content === 'string') {
      this.plans.set(id, { markdown: plan.content });
    } else return [];
    if (previous?.markdown !== undefined || plan?.type === 'markdown') {
      events.push({ type: 'native.message', nativeKind: 'plan', nativeId: id, label: 'Plan',
        text: plan?.content ?? '', removed: plan?.type !== 'markdown' });
    }
    if (previous?.items || plan?.type === 'items') {
      events.push({ type: 'todo.write', identified: true, items: [...this.plans.values()].flatMap(p => p.items ?? []) });
    }
    return events;
  }

  message(update) {
    const id = update.messageId;
    const message = this.messages.get(id) ?? { messageId: id, text: '', state: 'observed' };
    if ('senderSessionId' in update) message.from = update.senderSessionId;
    if ('recipientSessionId' in update) message.to = update.recipientSessionId;
    if (update.sessionUpdate === 'session_message_chunk') message.text += blockText(update.content);
    else if ('content' in update) message.text = contents(update.content);
    this.messages.set(id, message);
    return [{ type: 'agent.message', message: { ...message, replace: true } }];
  }

  compaction(update) {
    const id = update.compactionId;
    const entry = this.compactions.get(id) ?? { summary: '', status: 'in_progress' };
    if ('status' in update) entry.status = update.status;
    if ('error' in update) entry.error = update.error?.message ?? update.error;
    if ('summary' in update) entry.summary = contents(update.summary);
    if ('content' in update) entry.summary += blockText(update.content);
    this.compactions.set(id, entry);
    const done = ['completed', 'failed', 'cancelled'].includes(entry.status);
    return [{ type: done ? 'compaction.end' : 'compaction.start', compactionId: id,
      ...entry, ...(done && { ok: entry.status === 'completed' }) }];
  }
}

export function acpUpdates({ root, translator, create, notify, extension, configure, cancelRequests, external }) {
  const children = new Map();
  const main = new SessionUpdates(translator);
  function child(id, parent, patch) {
    const events = [];
    let entry = children.get(id);
    if (entry && entry.parent !== parent) return events;
    if (!entry) {
      const parentEntry = children.get(parent);
      entry = { parent, depth: (parentEntry?.depth ?? 0) + 1, lane: 'acp:' + id, stream: new SessionUpdates(create(id)) };
      children.set(id, entry);
    }
    for (const key of ['title', 'description', 'state', 'capabilities']) if (key in patch) entry[key] = patch[key];
    const status = entry.state?.state ?? 'unknown';
    if (status === 'idle') {
      events.push(...flush(entry));
      cancelRequests(id);
    }
    events.push({ type: 'subagent.start', parentCallId: entry.lane, agentId: id,
      ...(entry.depth > 1 && { parentAgentId: parent }), depth: entry.depth,
      description: entry.title || entry.description || id, background: true, status,
      canStop: !!entry.capabilities?.cancel, stopReason: entry.state?.stopReason });
    return events;
  }
  function flush(entry) {
    return entry.stream.translator.replayEnd().map(e => ({ ...e, parentCallId: entry.lane }));
  }
  return {
    result(params) {
      try { return extension?.({ method: 'session/prompt', params, sessionId: root })?.events ?? []; }
      catch { return [warning('Unable to process native turn metadata')]; }
    },
    lane: id => children.get(id)?.lane,
    owns: id => children.has(id),
    permission: id => children.get(id)?.stream.translator,
    get hasChildren() { return children.size > 0; },
    finish: live => [...children.values()].filter(entry => !live || !entry.state).flatMap(flush),
    interrupt(id) {
      const entry = children.get(id);
      if (!entry?.capabilities?.cancel || !['running', 'requires_action'].includes(entry.state?.state))
        throw new Error('This subagent cannot be interrupted');
      cancelRequests(id);
      notify('session/cancel', { sessionId: id });
    },
    update(method, params) {
      const target = params?.sessionId ?? root;
      if (target !== root && !children.has(target)) return [];
      let mapped;
      try { mapped = extension?.({ method, params, sessionId: root }); }
      catch { return [warning('Unable to process a native session update')]; }
      const id = mapped?.childId ?? target;
      const extra = mapped?.events ?? [];
      const scoped = () => {
        if (id === root) return extra;
        const initial = children.has(id) ? [] : child(id, target, mapped);
        return [...initial, ...extra.map(e => ({ ...e, parentCallId: children.get(id).lane }))];
      };
      if (mapped?.consume) return scoped();
      if (id === root && typeof mapped?.running === 'boolean')
        return [...external(mapped.running, mapped.usage), ...extra];
      if (method !== 'session/update' && !mapped?.update)
        return scoped();
      const update = mapped?.update ?? params?.update;
      if (typeof update?.sessionUpdate !== 'string') return scoped();
      if (update.sessionUpdate === 'subagent_update') {
        if (!update.sessionId || update.sessionId === root) return [];
        return child(update.sessionId, target, update);
      }
      if (id === root) return [...main.read(update), ...configure(update), ...extra];
      const events = children.has(id) ? [] : child(id, target, mapped);
      const entry = children.get(id);
      for (const event of [...entry.stream.read(update), ...extra]) events.push({ ...event, parentCallId: entry.lane });
      return events;
    },
  };
}
