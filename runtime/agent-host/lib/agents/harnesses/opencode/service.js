import { setTimeout as wait } from 'node:timers/promises';
import { action, done, input, panel, select, text } from '../../session-panels.js';
import { cleanAgentDiagnostic } from '../../diagnostics.js';

export function openCodeService(url, authorization) {
  const clients = new Map();
  let stream;
  async function call(path, body, signal, method = body ? 'POST' : 'GET') {
    const reply = await fetch(url + path, { redirect: 'error', method, signal,
      headers: { authorization, 'Content-Type': 'application/json' },
      ...(body && { body: JSON.stringify(body) }) });
    if (!reply.ok) {
      await reply.body?.cancel();
      throw new Error('OpenCode request failed (' + reply.status + ')');
    }
    return reply.json();
  }
  function dispatch({ type, properties }) {
    const client = clients.get(properties?.sessionID);
    if (!client) return;
    const { status, info, part } = properties;
    if (type === 'session.status' && status.type === 'retry') {
      client.emit([{ type: 'notice', level: 'warning', text: 'Retry ' + status.attempt + ' · ' +
        cleanAgentDiagnostic(status.message) + ' · ' + new Date(status.next).toLocaleTimeString() }]);
    }
    if (type === 'message.part.updated' && part.type === 'text' && client.active === part.messageID)
      client.parts.set(part.id, part.text);
    if (type !== 'message.updated' || info.role !== 'assistant' || !info.summary) return;
    const compactionId = info.id;
    if (!info.time.completed && !info.error) {
      if (client.active === compactionId) return;
      client.active = compactionId;
      client.parts.clear();
      client.emit([{ type: 'compaction.start', compactionId, status: 'in_progress' }]);
      return;
    }
    const summary = client.active === compactionId ? [...client.parts.values()].join('\n') : '';
    client.active = undefined;
    client.parts.clear();
    client.emit([{ type: 'compaction.end', compactionId, ok: !info.error, status: info.error ? 'failed' : 'completed', summary }]);
  }
  async function listen(signal) {
    while (!signal.aborted) {
      try {
        const res = await fetch(url + '/event', { signal, headers: { authorization, accept: 'text/event-stream' }, redirect: 'error' });
        if (!res.ok || !res.headers.get('content-type')?.startsWith('text/event-stream')) {
          await res.body?.cancel();
          return;
        }
        let buffer = '';
        for await (const chunk of res.body.pipeThrough(new TextDecoderStream())) {
          if (signal.aborted) return;
          const blocks = (buffer + chunk).split(/\r?\n\r?\n/);
          buffer = blocks.pop();
          for (const block of blocks) {
            const data = block.split(/\r?\n/).filter(s => s.startsWith('data:')).map(s => s.slice(5)).join('\n');
            if (data) dispatch(JSON.parse(data));
          }
        }
      } catch { if (signal.aborted) return; }
      await wait(1000, undefined, { signal, ref: false }).catch(() => {});
    }
  }
  function close() {
    stream?.abort();
    stream = undefined;
    clients.clear();
  }
  return { call, close, watch(id, emit) {
    clients.set(id, { emit, parts: new Map() });
    if (!stream) {
      stream = new AbortController();
      void listen(stream.signal);
    }
    return () => {
      clients.delete(id);
      if (!clients.size) close();
    };
  } };
}

export function panels({ providers }) {
  if (!providers) return [];
  const title = 'Provider sign-in';
  const request = (signal, path, data) => providers('/provider/' + path, data,
    AbortSignal.any([signal, AbortSignal.timeout(data ? 120000 : 15000)]));
  async function open({ signal }) {
    const methods = new Map();
    for (const [provider, list] of Object.entries(await request(signal, 'auth')))
      list.forEach((m, method) => {
        if (m.type === 'oauth') methods.set(provider + ' · ' + m.label + ' · ' + (method + 1),
          { path: encodeURIComponent(provider) + '/oauth/', method, prompts: m.prompts ?? [], inputs: {} });
      });
    if (!methods.size) return done('No OAuth sign-in methods reported.');
    return { title, state: methods, components: [select('provider', 'Provider', [...methods.keys()])],
      actions: [action('select', 'Continue')] };
  }
  return [panel('provider-login', title, open, async ({ signal, state, values, action: id }) => {
    if (id === 'finish') {
      const ok = await request(signal, state.path + 'callback', { method: state.method, code: values.code });
      return done(ok ? 'Signed in. Reopen the session to refresh providers.' : 'Sign-in failed.');
    }
    if (id === 'select') state = state.get(values.provider);
    else state.inputs[state.prompt.key] = state.options?.get(values.answer) ?? values.answer;
    while (state.prompts.length) {
      const prompt = state.prompts.shift();
      const { when } = prompt;
      if (when && (state.inputs[when.key] === when.value) !== (when.op === 'eq')) continue;
      const options = prompt.type === 'select' && new Map(prompt.options.map((o, i) => [i + 1 + ' · ' + o.label, o.value]));
      return { title, state: { ...state, prompt, options: options || undefined },
        components: [options ? select('answer', prompt.message, [...options.keys()]) : input('answer', prompt.message)],
        actions: [action('answer', 'Continue')] };
    }
    const auth = await request(signal, state.path + 'authorize', { method: state.method, inputs: state.inputs });
    return { title, state: { path: state.path, method: state.method },
      components: [text('Open in browser', auth.url), text('Instructions', auth.instructions),
        ...(auth.method === 'code' ? [{ ...input('code', 'Authorization code'), secret: true }] : [])],
      actions: [action('finish', 'Complete sign-in')] };
  })];
}
