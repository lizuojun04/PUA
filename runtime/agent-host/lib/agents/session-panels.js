import { managedResources } from './mcp-resources.js';
import { full } from './session-modes.js';
import { initialOptions } from './session-setup.js';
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

export function promptPicker(title, { history, older }, { field, label: caption, scope, actions, extra = [] }) {
  return async function pick(cursor) {
    const page = cursor == null ? { events: history(), next: older?.available() ? 0 : undefined } : await older.read(cursor);
    const prompts = page.events.filter(e => !e.parentCallId && e.type === 'user.message' && e.anchor &&
      (!e.source || e.source === 'user')).reverse();
    const anchors = new Map(prompts.map((row, i) => [label(row, i), row.anchor]));
    return { title, state: { anchors, next: page.next }, components: anchors.size ?
      [text('Scope', scope), select(field, caption, [...anchors.keys()]), ...extra] :
      [text('History', 'No saved user messages in this view.')],
      actions: [...(anchors.size ? actions : []), ...(page.next != null ? [action('older', 'Earlier messages')] : []),
        ...(cursor != null ? [action('latest', 'Latest messages')] : [])] };
  };
}

function rewindPanel(api, context) {
  const { idle } = context;
  const title = 'Rewind';
  const modes = api.preview ? ['conversation', 'files', 'both'] : ['conversation'];
  const pick = promptPicker(title, context, {
    field: 'prompt', label: 'Start before',
    scope: 'Creates a new session before the selected message. The original session stays intact.',
    extra: api.preview ? [select('mode', 'Restore', modes)] : [], actions: [action('preview', 'Review changes')],
  });
  return panel('rewind', 'Rewind from a saved user message', () => pick(), async ({ state, values, action: id }) => {
    if (id === 'older' || id === 'latest') return pick(id === 'older' ? state.next : undefined);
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

export function resourceContent(c) {
  if (c.text != null) return text(c.uri, c.text);
  const mime = c.mimeType?.split(';')[0] || 'application/octet-stream';
  if (typeof c.blob !== 'string') return text(c.uri, '[' + mime + ']');
  const bytes = Buffer.from(c.blob, 'base64');
  if (/^text\//.test(mime)) return text(c.uri, bytes.toString());
  return { type: /^image\/(png|jpeg|webp|bmp|gif)$/i.test(mime) ? 'image' : 'file',
    label: c.uri, mime, text: bytes.toString('base64') };
}

export function resourcePanel(read) {
  const title = 'Read MCP resource';
  return panel('mcp-resource', title, () => ({ title, components: [input('server', 'MCP server'), input('uri', 'Resource URI')],
    actions: [action('read', 'Read')] }), async ({ values }) => {
    const { contents } = await read(values.server, values.uri);
    return { title, components: contents.length ? contents.map(resourceContent) :
      [text('Resource', 'Empty response')] };
  });
}

export function sessionPanels(live, policy, refresh, submit) {
  const { session } = live;
  const { rewind, pendingRetraction, native } = session.capabilities;
  const history = () => {
    const events = logOf(live).filter(e => !e.parentCallId);
    return events.slice(events.findLastIndex(e => e.type === 'session.reset') + 1);
  };
  const older = {
    available: () => !!live.older,
    async read(cursor) {
      const source = live.older;
      const page = await source.read(cursor);
      if (source !== live.older) throw new Error('History was replaced');
      return page;
    },
  };
  const context = { history, older, refresh, submit, idle: () => session.status === 'idle' && !live.activeTurn &&
    !live.activity.background && !live.queue.length && !live.nativePending && !live.cancellation };
  const panels = live.lent?.mcp ? managedResources(live.lent.mcp) : [];
  const { setup, sessionDetails, auth } = session.capabilities;
  if (sessionDetails) {
    const open = async () => {
      const cells = sessionDetails.read().map(([key, value]) => text(key, value));
      if (auth) cells.push(text('Account', (await auth.status()).lines.join('\n')));
      return { title: 'Session details', components: cells.length ? cells : [text('Status', 'No details reported yet.')],
        actions: [action('refresh', 'Refresh'), ...(auth?.logout ? [
          action('logout', 'Sign out', 'Sign out of this agent on the host? Other sessions can be affected.'),
        ] : [])] };
    };
    panels.push(panel('session-details', 'Session usage and authentication', open, async ({ action }) => {
      if (action === 'refresh') return open();
      if (!context.idle()) return done('Wait for all active work to finish.');
      await auth.logout();
      return done('Signed out.');
    }));
  }
  if (setup) {
    const title = 'New session options';
    panels.push(panel('session-options', title, async ({ signal, cwd }) => {
      const config = await setup.options(AbortSignal.any([signal, AbortSignal.timeout(15000)]));
      const initialMode = await live.defaultMode?.();
      const { fields, changes } = initialOptions(config.configOptions ?? [], live.access, initialMode);
      return { title, state: changes, components: [text('Workspace', cwd),
        ...(config.modes ? [text('Initial mode', initialMode === full ? 'Full Access' : initialMode ?? config.modes.currentModeId)] : []), ...fields],
        actions: [action('create','Start new session','Create a session in this workspace with the selected options?')] };
    }, async ({ state, values }) => {
      const { configOptions, mode } = state(values);
      const key = await setup.create(configOptions, mode);
      return done('Created session · ' + key);
    }));
  }
  if (rewind?.rewind) panels.push(rewindPanel(rewind, context));
  if (pendingRetraction?.remove) panels.push(retractionPanel(pendingRetraction, history));
  if (native && policy.panels) {
    const rows = policy.panels(native, context);
    for (const row of rows) if (typeof row?.panel?.open === 'function') panels.push(row);
  }
  return panels;
}
