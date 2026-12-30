import { logOf } from './session-history.js';

export const text = (label, text) => ({ type: 'text', label, text });
export const input = (id, label, value = '') => ({ type: 'input', id, label, value, required: true });
export const select = (id, label, options) => ({ type: 'select', id, label, options });
export const action = (id, label, confirm) => ({ id, label, confirm });
export const done = notice => ({ closed: true, notice });
export const panel = (name, description, open, action) => ({
  name: 'pua/' + name, description, panel: { open, action },
});

function label(row, i) {
  return (i + 1) + ' · ' + row.text.replace(/\s+/g, ' ').slice(0, 96);
}

function rewindPanel(api, { history, idle }) {
  const title = 'Rewind';
  const modes = api.preview ? ['conversation', 'files', 'both'] : ['conversation'];
  return panel('rewind', 'Rewind from a saved user message', () => {
    const prompts = history().filter(e => e.type === 'user.message' && e.anchor && (!e.source || e.source === 'user')).reverse();
    if (!prompts.length) return { title, components: [text('History', 'No saved user messages in this view.')] };
    const anchors = new Map(prompts.map((row, i) => [label(row, i), row.anchor]));
    return { title, state: { anchors }, components: [
      text('Conversation', 'Creates a new session before the selected message. The original session stays intact.'),
      select('prompt', 'Start before', [...anchors.keys()]),
      ...(api.preview ? [select('mode', 'Restore', modes)] : []),
    ], actions: [action('preview', 'Review changes')] };
  }, async ({ state, values, action: id }) => {
    if (!idle()) return done('Finish the current turn and queued work before rewinding.');
    if (id === 'preview') {
      const anchor = state.anchors.get(values.prompt);
      const mode = values.mode ?? 'conversation';
      const components = [text(mode, values.prompt)];
      if (mode !== 'conversation') {
        const preview = await api.preview(anchor);
        components.push(text('Checkpoint files', preview.filesChanged.join('\n') || 'No files changed'),
          text('Scope', 'Shell commands and external side effects are not undone.'));
      }
      return { title, components, state: { anchor, mode }, actions: [
        action('apply', 'Rewind', mode === 'conversation' ? 'Create a new session?' : 'Restore checkpoint files in the current workspace?'),
      ] };
    }
    const result = await api.rewind(state.anchor, state.mode);
    if (result.kind === 'refused') return done(result.reason);
    const components = [];
    if (result.files) components.push(text('Files restored', result.files.filesChanged.join('\n') || 'No files changed'));
    if (result.conversationError) components.push(text('Conversation rewind failed', result.conversationError));
    else if (state.mode !== 'files') components.push(text('New session · open in Sessions', result.session.sessionId));
    return { title, components };
  });
}

function retractionPanel(api, history) {
  const title = 'Withdraw queued message';
  return panel('withdraw', title, () => {
    const items = history().findLast(e => e.type === 'pending.changed')?.items.filter(i => i.placement !== 'steer') ?? [];
    const ids = new Map(items.map((item, i) => [label(item, i), item.id]));
    if (!ids.size) return { title, components: [text('Queue', 'No waiting messages.')] };
    return { title, state: ids, components: [select('queued', 'Queued message', [...ids.keys()])],
      actions: [action('withdraw', 'Withdraw', 'Remove this message from the queue?')] };
  }, async ({ state, values }) => done(await api.remove(state.get(values.queued)) ? 'Withdrawn' : 'Message is no longer queued.'));
}

export function resourcePanel(read) {
  const title = 'Read MCP resource';
  return panel('mcp-resource', title, () => ({ title, components: [input('server', 'MCP server'), input('uri', 'Resource URI')],
    actions: [action('read', 'Read')] }), async ({ values }) => {
    const { contents } = await read(values.server, values.uri);
    return { title, components: contents.length ? contents.map(c => text(c.uri, c.text ?? '[' + (c.mimeType || 'binary') + ']')) :
      [text('Resource', 'Empty response')] };
  });
}

export function sessionPanels(live, policy, refresh) {
  const { session } = live;
  const { rewind, pendingRetraction, native } = session.capabilities;
  const history = () => {
    const events = logOf(live).filter(e => !e.parentCallId);
    return events.slice(events.findLastIndex(e => e.type === 'session.reset') + 1);
  };
  const context = { history, refresh, idle: () => session.status === 'idle' && !live.activeTurn &&
    !live.activity.background && !live.queue.length && !live.nativePending && !live.cancellation };
  const panels = [];
  if (rewind?.rewind) panels.push(rewindPanel(rewind, context));
  if (pendingRetraction?.remove) panels.push(retractionPanel(pendingRetraction, history));
  if (native && policy.panels) {
    const rows = policy.panels(native, context);
    for (const row of rows) if (typeof row?.panel?.open === 'function') panels.push(row);
  }
  return panels;
}
