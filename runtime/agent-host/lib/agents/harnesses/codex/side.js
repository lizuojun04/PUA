import { randomUUID } from 'node:crypto';
import { cleanAgentDiagnostic } from '../../diagnostics.js';
import { action, done, input, select, text } from '../../session-panels.js';
import { forkItems, policy } from './side-policy.js';

const title = 'Side conversation';
const refresh = action('refresh', 'Refresh');
const ask = action('ask', 'Ask');
const question = () => input('prompt', 'Side question');

function requestForm(request) {
  if (request.options) {
    const info = [request.command, request.reason, request.description, request.blockedPath].filter(Boolean);
    return {
      components: [text(request.displayName || request.toolName, info.join('\n'))],
      actions: request.options.map((o, i) => action('choice' + i, o.label, o.kind.startsWith('allow') ? 'Allow this side conversation request?' : undefined)),
    };
  }
  const components = request.questions.flatMap((q, i) => {
    const options = q.options?.map(o => o.label) ?? [];
    if (!options.length || q.secret) return [{ ...input('q' + i, q.question), secret: q.secret }];
    const details = q.options.filter(o => o.description).map(o => o.label + ' · ' + o.description);
    return [...(details.length ? [text(q.header ?? 'Options', details.join('\n'))] : []),
      select('q' + i, q.question, options),
      ...(q.hideCustomInput ? [] : [{ ...input('custom' + i, 'Custom answer (overrides selection)'), required: false }])];
  });
  return { components, actions: [action('answer', 'Answer')] };
}

async function start(api, signal, cwd) {
  const { config } = await api.call('config/read', { cwd });
  signal.throwIfAborted();
  const instructions = config.developer_instructions;
  const { thread } = await api.call('thread/fork', {
    threadId: api.threadId, ephemeral: true, excludeTurns: true, threadSource: 'tui_side_chat',
    model: api.sideModel || undefined, developerInstructions: instructions?.trim() ? instructions + '\n\n' + policy : policy,
  });
  const threadId = thread.id;
  if (!threadId || threadId === api.threadId) throw new Error('No separate side thread');
  let connection, turnId, completed, closed, lost;
  const messages = [], requests = new Map(), deltas = new Map();
  const interrupt = async () => {
    if (turnId) await api.call('turn/interrupt', { threadId, turnId });
  };
  function close() {
    closed = true;
    connection?.detach();
    if (!lost) void interrupt().catch(() => {}).finally(() => api.call('thread/unsubscribe', { threadId }).catch(() => {}));
  }
  signal.addEventListener('abort', close, { once: true });
  try {
    signal.throwIfAborted();
    if (!thread.ephemeral) throw new Error('Expected a temporary side thread');
    await api.call('thread/inject_items', { threadId, items: forkItems() });
    signal.throwIfAborted();
  } catch (error) {
    signal.removeEventListener('abort', close);
    if (!closed) close();
    throw error;
  }
  function notify(method, p) {
    if (method === 'turn/started') turnId = p.turn.id;
    if (method === 'item/agentMessage/delta') deltas.set(p.itemId, (deltas.get(p.itemId) || '') + p.delta);
    if (method === 'item/completed' && p.item.type === 'agentMessage') {
      messages.push({ type: 'markdown', label: 'Reply', text: p.item.text || deltas.get(p.item.id) || '' });
      deltas.delete(p.item.id);
    }
    if (method === 'turn/completed') {
      if (p.turn.error || p.turn.status !== 'completed')
        messages.push(text('Turn', cleanAgentDiagnostic(p.turn.error?.message ?? '') || p.turn.status));
      for (const pending of deltas.values()) messages.push({ type: 'markdown', label: 'Reply', text: pending });
      deltas.clear();
      completed = p.turn.id;
      turnId = undefined;
    }
  }
  connection = api.attachSide(threadId, notify, events => {
    for (const event of events) {
      if (event.request) requests.set(event.request.requestId, event.request);
      else requests.delete(event.requestId);
    }
  }, () => void interrupt().catch(() => {}), () => { lost = true; });
  function view() {
    if (lost) return done('Side connection lost. Open a new side conversation.');
    const request = requests.values().next().value;
    const fields = request ? requestForm(request) : turnId ? {
      components: [text('Status', 'Working…')], actions: [refresh, action('stop', 'Stop side turn')],
    } : { components: [question()], actions: [ask] };
    return { title, state: { act, request }, components: [...messages,
      ...Array.from(deltas.values(), v => ({ type:'markdown', label:'Reply', text:v })), ...fields.components],
      actions: fields.actions };
  }
  async function act(id, values, request, images = []) {
    if (lost) return view();
    if (id === 'ask' && !turnId) {
      const { prompt } = values;
      const input = images.map(({ bytes, mediaType }) => ({ type: 'image', url: 'data:' + mediaType + ';base64,' + bytes.toString('base64') }));
      if (prompt) input.push({ type: 'text', text: prompt, text_elements: [] });
      const label = images.map((_, i) => '[Image #' + (i + 1) + ']').join(' ');
      messages.push(text('You', [prompt, label].filter(Boolean).join(' ')));
      const { turn } = await api.call('turn/start', { threadId, clientUserMessageId: randomUUID(),
        input });
      if (turn.status === 'inProgress' && completed !== turn.id) turnId = turn.id;
      if (closed) {
        await interrupt();
        return done('');
      }
    } else if (id === 'stop') await interrupt();
    else if (request && requests.get(request.requestId) === request) {
      requests.delete(request.requestId);
      if (request.options) {
        const choice = request.options[Number(id.slice(6))];
        connection.respond(request.requestId, { kind: choice.kind, optionId: choice.id });
      } else {
        const answers = request.questions.map((q, i) => {
          const custom = values['custom' + i]?.trim();
          return q.options?.length && !q.secret && !custom ? { selected: [values['q' + i]] } :
            { selected: [], custom: custom || values['q' + i] };
        });
        connection.answer(request.requestId, { answers });
      }
    }
    return view();
  }
  return act;
}

export function sideConversation(api) {
  async function send({ signal, state, action, values, cwd, images }) {
    const act = state?.act || await start(api, signal, cwd);
    return act(action, values, state?.request, images);
  }
  return { name: 'side', aliases: ['btw'], description: title, argumentHint: '[question]', panel: {
    acceptsImages: true,
    open: ({ args, signal, cwd, images }) => args || images?.length ? send({ signal, cwd, images, action: 'ask', values: { prompt: args } }) :
      { title, components: [question()], actions: [ask] },
    action: send,
  } };
}
