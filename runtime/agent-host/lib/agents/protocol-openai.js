import { randomBytes } from 'node:crypto';
import { unsupportedTranslation, isObj, genId, nowSec, safeParseJsonObj, stringifyArgs, parseDataUri, effortToBudget, extractText, pushMessage, normalizeFinishReason } from './protocol-shared.js';

export function decodeRequest(body, opts = {}) {
  const system = [];
  const messages = [];
  const callIdToName = new Map();

  for (const msg of Array.isArray(body.messages) ? body.messages : []) {
    if (!isObj(msg)) continue;
    if (!['developer','system','assistant','user','tool'].includes(msg.role)) unsupportedTranslation('message role');
    if (Array.isArray(msg.content)) for (const part of msg.content) {
      if (typeof part !== 'string' && part?.type !== 'text' && !(part?.type === 'image_url' && msg.role === 'user'))
        unsupportedTranslation('message content ' + part?.type);
    }
    if (msg.role === 'system' || msg.role === 'developer') {
      const text = extractText(msg.content);
      if (text && msg.role === 'system' && messages.length === 0) system.push(text);
      else if (text) messages.push({ role: msg.role, parts: [{ type: 'text', text }] });
      continue;
    }
    if (msg.role === 'tool') {
      const id = msg.tool_call_id || '';
      const name = msg.name || callIdToName.get(id);
      pushMessage(messages, 'user', [{
        type: 'tool_result',
        id,
        name,
        content: extractText(msg.content),
        isError: false,
      }]);
      continue;
    }
    if (msg.role === 'assistant') {
      const parts = [];
      if (typeof msg.content === 'string' && msg.content) {
        parts.push({ type: 'text', text: msg.content });
      } else if (Array.isArray(msg.content)) {
        const text = extractText(msg.content);
        if (text) parts.push({ type: 'text', text });
      }
      if (Array.isArray(msg.tool_calls)) {
        for (const tc of msg.tool_calls) {
          if (!isObj(tc)) continue;
          const id = tc.id || genId('call');
          const name = tc.function?.name || tc.name || 'tool';
          const argsStr = stringifyArgs(tc.function?.arguments ?? tc.arguments);
          callIdToName.set(id, name);
          parts.push({ type: 'tool_call', id, name, arguments: argsStr, argsObj: safeParseJsonObj(argsStr) });
        }
      }
      pushMessage(messages, 'assistant', parts);
      continue;
    }

    const parts = [];
    if (typeof msg.content === 'string') {
      parts.push({ type: 'text', text: msg.content });
    } else if (Array.isArray(msg.content)) {
      for (const block of msg.content) {
        if (typeof block === 'string') {
          parts.push({ type: 'text', text: block });
        } else if (!isObj(block)) {
          continue;
        } else if (block.type === 'text') {
          parts.push({ type: 'text', text: block.text ?? '' });
        } else if (block.type === 'image_url') {
          const rawUrl = typeof block.image_url === 'string' ? block.image_url : block.image_url?.url;
          if (rawUrl) {
            const parsed = parseDataUri(rawUrl);
            parts.push(parsed
              ? { type: 'image', mimeType: parsed.mimeType, data: parsed.data, url: rawUrl }
              : { type: 'image', url: rawUrl });
          }
        }
      }
    }
    pushMessage(messages, 'user', parts);
  }

  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const t of body.tools) {
      if (t?.type !== 'function' || !t.function?.name) unsupportedTranslation('tool ' + t?.type);
      tools.push({
        name: t.function.name,
        description: t.function.description,
        parameters: t.function.parameters ?? { type: 'object', properties: {} },
      });
    }
  }

  let toolChoice;
  if (typeof body.tool_choice === 'string') {
    if (body.tool_choice === 'auto' || body.tool_choice === 'none' || body.tool_choice === 'required') {
      toolChoice = { type: body.tool_choice };
    }
  } else if (isObj(body.tool_choice) && body.tool_choice.type === 'function' && body.tool_choice.function?.name) {
    toolChoice = { type: 'tool', name: body.tool_choice.function.name };
  }

  let reasoning;
  if (typeof body.reasoning_effort === 'string') {
    reasoning = { effort: body.reasoning_effort, budgetTokens: effortToBudget(body.reasoning_effort) };
  }

  const stopSequences = typeof body.stop === 'string' ? [body.stop]
    : Array.isArray(body.stop) ? body.stop.filter(s => typeof s === 'string') : undefined;

  return {
    model: opts.model ?? body.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls: typeof body.parallel_tool_calls === 'boolean' ? body.parallel_tool_calls : undefined,
    maxTokens: typeof body.max_completion_tokens === 'number' ? body.max_completion_tokens
      : typeof body.max_tokens === 'number' ? body.max_tokens : undefined,
    temperature: typeof body.temperature === 'number' ? body.temperature : undefined,
    topP: typeof body.top_p === 'number' ? body.top_p : undefined,
    stopSequences,
    reasoning,
    stream: Boolean(body.stream),
  };
}

export function encodeRequest(ir, opts = {}) {
  const messages = [];
  if (ir.system.length > 0) {
    messages.push({ role: 'system', content: ir.system.join('\n\n') });
  }

  for (const msg of ir.messages) {
    if (msg.role === 'developer' || msg.role === 'system') {
      messages.push({ role: msg.role, content: msg.parts[0].text });
      continue;
    }
    if (msg.role === 'user') {
      const toolResults = msg.parts.filter(p => p.type === 'tool_result');
      const otherParts = msg.parts.filter(p => p.type === 'text' || p.type === 'image');
      for (const tr of toolResults) {
        messages.push({
          role: 'tool',
          tool_call_id: tr.id,
          content: tr.isError ? `[Error] ${tr.content}` : tr.content,
        });
      }
      if (otherParts.length > 0) {
        const hasImage = otherParts.some(p => p.type === 'image');
        if (!hasImage) {
          messages.push({ role: 'user', content: otherParts.map(p => p.text).join('\n') });
        } else {
          messages.push({
            role: 'user',
            content: otherParts.map(p => (p.type === 'image'
              ? { type: 'image_url', image_url: { url: p.url || `data:${p.mimeType || 'image/png'};base64,${p.data}` } }
              : { type: 'text', text: p.text })),
          });
        }
      }
    } else {
      const textParts = msg.parts.filter(p => p.type === 'text' && p.text);
      const toolCalls = msg.parts.filter(p => p.type === 'tool_call');
      if (textParts.length === 0 && toolCalls.length === 0) continue;
      const entry = {
        role: 'assistant',
        content: textParts.length > 0 ? textParts.map(p => p.text).join('') : null,
      };
      if (toolCalls.length > 0) {
        entry.tool_calls = toolCalls.map(tc => ({
          id: tc.id,
          type: 'function',
          function: { name: tc.name, arguments: tc.arguments || '{}' },
        }));
      }
      messages.push(entry);
    }
  }

  const out = {
    model: opts.model ?? ir.model,
    messages,
    stream: Boolean(ir.stream),
  };

  if (ir.stream && !opts.omitStreamOptions) {
    out.stream_options = { include_usage: true };
  }
  if (ir.tools.length > 0) {
    out.tools = ir.tools.map(t => ({
      type: 'function',
      function: {
        name: t.name,
        ...(t.description ? { description: t.description } : {}),
        parameters: t.parameters ?? { type: 'object', properties: {} },
      },
    }));
  }
  if (ir.toolChoice) {
    if (ir.toolChoice.type === 'tool') {
      out.tool_choice = { type: 'function', function: { name: ir.toolChoice.name } };
    } else {
      out.tool_choice = ir.toolChoice.type;
    }
  }
  if (ir.parallelToolCalls !== undefined) out.parallel_tool_calls = ir.parallelToolCalls;
  if (ir.maxTokens !== undefined) {
    if (opts.legacyMaxTokens) out.max_tokens = ir.maxTokens;
    else out.max_completion_tokens = ir.maxTokens;
  }
  if (ir.temperature !== undefined) out.temperature = ir.temperature;
  if (ir.topP !== undefined) out.top_p = ir.topP;
  if (ir.stopSequences?.length) out.stop = ir.stopSequences;
  if (ir.reasoning?.effort) {
    if (opts.passReasoningEffort === false) unsupportedTranslation('reasoning_effort');
    out.reasoning_effort = ir.reasoning.effort;
  }
  return out;
}

export function decodeResponse(body, opts = {}) {
  const sigStore = opts.thoughtSignatureStore;
  const out = {
    id: genId('resp'),
    model: opts.model ?? body?.model ?? '',
    thinking: '',
    thinkingSignature: '',
    text: '',
    toolCalls: [],
    finishReason: 'stop',
    usage: { inputTokens: 0, outputTokens: 0, cachedTokens: 0, reasoningTokens: 0 },
  };

  out.id = body.id || out.id;
  out.model = body.model || out.model;
  const choice = body.choices?.[0];
  const msg = choice?.message ?? {};
  out.thinking = msg.reasoning_content ?? msg.reasoning ?? '';
  out.text = typeof msg.content === 'string' ? msg.content : extractText(msg.content);
  for (const tc of Array.isArray(msg.tool_calls) ? msg.tool_calls : []) {
    const id = tc.id || genId('call');
    const name = tc.function?.name || 'tool';
    const argsStr = stringifyArgs(tc.function?.arguments);
    out.toolCalls.push({ id, name, arguments: argsStr, argsObj: safeParseJsonObj(argsStr) });
  }
  out.finishReason = normalizeFinishReason(choice?.finish_reason, out.toolCalls.length > 0);
  if (isObj(body.usage)) {
    out.usage.inputTokens = body.usage.prompt_tokens ?? 0;
    out.usage.outputTokens = body.usage.completion_tokens ?? 0;
    out.usage.cachedTokens = body.usage.prompt_tokens_details?.cached_tokens ?? 0;
    out.usage.reasoningTokens = body.usage.completion_tokens_details?.reasoning_tokens ?? 0;
  }
  return out;
}

export function encodeResponse(resp, opts = {}) {
  const model = opts.model ?? resp.model;
  const created = nowSec();
  const u = resp.usage;

  const message = {
    role: 'assistant',
    content: resp.text || (resp.toolCalls.length > 0 ? null : ''),
    ...(resp.thinking ? { reasoning_content: resp.thinking } : {}),
    ...(resp.toolCalls.length > 0 ? {
      tool_calls: resp.toolCalls.map(tc => ({
        id: tc.id,
        type: 'function',
        function: { name: tc.name, arguments: tc.arguments || '{}' },
      })),
    } : {}),
  };
  return {
    id: resp.id.startsWith('chatcmpl-') ? resp.id : `chatcmpl-${randomBytes(8).toString('hex')}`,
    object: 'chat.completion',
    created,
    model,
    choices: [{ index: 0, message, finish_reason: resp.finishReason }],
    usage: {
      prompt_tokens: u.inputTokens,
      completion_tokens: u.outputTokens,
      total_tokens: u.inputTokens + u.outputTokens,
      prompt_tokens_details: { cached_tokens: u.cachedTokens },
      completion_tokens_details: { reasoning_tokens: u.reasoningTokens },
    },
  };
}

export function createUpstreamStreamDecoder(opts = {}) {
  const sigStore = opts.thoughtSignatureStore;
  let started = false;
  let finished = false;
  let hadToolCalls = false;
  let pendingFinishReason = null;

  const ensureStart = (events, id, model, usage) => {
    if (started) return;
    started = true;
    events.push({ type: 'start', id, model: model || opts.model || '', ...(usage ? { usage } : {}) });
  };

  const openTools = new Map();
  return {
    push(frame) {
      const events = [];
      const raw = frame.data.trim();
      if (!raw) return events;
      if (raw === '[DONE]') return this.finish();
      let chunk;
      try { chunk = JSON.parse(raw); } catch { return events; }
      if (isObj(chunk.error)) {
        finished = true;
        events.push({ type: 'error', message: chunk.error.message || JSON.stringify(chunk.error), code: chunk.error.code || chunk.error.type });
        return events;
      }
      ensureStart(events, chunk.id, chunk.model);
      if (isObj(chunk.usage)) {
        events.push({
          type: 'usage',
          inputTokens: chunk.usage.prompt_tokens,
          outputTokens: chunk.usage.completion_tokens,
          cachedTokens: chunk.usage.prompt_tokens_details?.cached_tokens ?? 0,
          reasoningTokens: chunk.usage.completion_tokens_details?.reasoning_tokens ?? 0,
        });
      }
      const choice = chunk.choices?.[0];
      if (choice) {
        const delta = choice.delta ?? {};
        const thinking = delta.reasoning_content ?? delta.reasoning;
        if (typeof thinking === 'string' && thinking.length > 0) {
          events.push({ type: 'thinking_delta', text: thinking });
        }
        if (typeof delta.content === 'string' && delta.content.length > 0) {
          events.push({ type: 'text_delta', text: delta.content });
        }
        if (Array.isArray(delta.tool_calls)) {
          for (const tc of delta.tool_calls) {
            const idx = tc.index ?? 0;
            let state = openTools.get(idx);
            if (!state) {
              const id = tc.id || genId('call');
              const name = tc.function?.name || 'tool';
              state = { id, name };
              openTools.set(idx, state);
              hadToolCalls = true;
              events.push({ type: 'tool_call_start', index: idx, id, name });
            }
            const argDelta = tc.function?.arguments;
            if (typeof argDelta === 'string' && argDelta.length > 0) {
              events.push({ type: 'tool_call_delta', index: idx, id: state.id, argumentsDelta: argDelta });
            }
          }
        }
        if (choice.finish_reason) {
          for (const [idx, state] of openTools) {
            events.push({ type: 'tool_call_end', index: idx, id: state.id });
          }
          openTools.clear();
          pendingFinishReason = normalizeFinishReason(choice.finish_reason, hadToolCalls);
        }
      }
      return events;
    },
    finish() {
      if (finished || !started) return [];
      finished = true;
      const events = [];
      for (const [idx, state] of openTools) {
        events.push({ type: 'tool_call_end', index: idx, id: state.id });
      }
      openTools.clear();
      events.push({ type: 'finish', reason: normalizeFinishReason(pendingFinishReason ?? 'stop', hadToolCalls) });
      return events;
    },
  };
}

export function createDownstreamStreamEncoder(opts = {}) {
  const model = opts.model || '';
  const usage = { inputTokens: 0, outputTokens: 0, cachedTokens: 0, reasoningTokens: 0 };
  const mergeUsage = ev => {
    if (ev.inputTokens !== undefined) usage.inputTokens = ev.inputTokens;
    if (ev.outputTokens !== undefined) usage.outputTokens = ev.outputTokens;
    if (ev.cachedTokens !== undefined) usage.cachedTokens = ev.cachedTokens;
    if (ev.reasoningTokens !== undefined) usage.reasoningTokens = ev.reasoningTokens;
  };

  const chatId = `chatcmpl-${randomBytes(8).toString('hex')}`;
  const created = nowSec();
  let sentRole = false;
  let done = false;
  let hasToolCalls = false;
  let nextToolIdx = 0;
  const toolIndices = new Map();

  const chunk = (choices, extra) => `data: ${JSON.stringify({ id: chatId, object: 'chat.completion.chunk', created, model, choices, ...extra })}\n\n`;
  const roleDelta = () => {
    if (sentRole) return {};
    sentRole = true;
    return { role: 'assistant' };
  };
  const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);

  return {
    push(ev) {
      const out = [];
      if (done) return out;
      if (ev.type === 'start') {
        if (ev.usage) mergeUsage(ev.usage);
      } else if (ev.type === 'usage') {
        mergeUsage(ev);
      } else if (ev.type === 'thinking_delta' && ev.text) {
        out.push(chunk([{ index: 0, delta: { ...roleDelta(), reasoning_content: ev.text }, finish_reason: null }]));
      } else if (ev.type === 'text_delta' && ev.text) {
        out.push(chunk([{ index: 0, delta: { ...roleDelta(), content: ev.text }, finish_reason: null }]));
      } else if (ev.type === 'tool_call_start') {
        hasToolCalls = true;
        const idx = nextToolIdx++;
        toolIndices.set(toolKey(ev), idx);
        out.push(chunk([{
          index: 0,
          delta: {
            ...roleDelta(),
            tool_calls: [{ index: idx, id: ev.id || genId('call'), type: 'function', function: { name: ev.name || 'tool', arguments: '' } }],
          },
          finish_reason: null,
        }]));
      } else if (ev.type === 'tool_call_delta' && ev.argumentsDelta) {
        const idx = toolIndices.get(toolKey(ev)) ?? 0;
        out.push(chunk([{
          index: 0,
          delta: { tool_calls: [{ index: idx, function: { arguments: ev.argumentsDelta } }] },
          finish_reason: null,
        }]));
      } else if (ev.type === 'finish') {
        done = true;
        const reason = hasToolCalls ? 'tool_calls'
          : ev.reason === 'length' ? 'length'
            : ev.reason === 'content_filter' ? 'content_filter' : 'stop';
        out.push(chunk([{ index: 0, delta: {}, finish_reason: reason }]));
        out.push(chunk([], {
          usage: {
            prompt_tokens: usage.inputTokens,
            completion_tokens: usage.outputTokens,
            total_tokens: usage.inputTokens + usage.outputTokens,
            prompt_tokens_details: { cached_tokens: usage.cachedTokens },
            completion_tokens_details: { reasoning_tokens: usage.reasoningTokens },
          },
        }));
        out.push('data: [DONE]\n\n');
      } else if (ev.type === 'error') {
        done = true;
        out.push(`data: ${JSON.stringify({ error: { message: ev.message, type: ev.code || 'upstream_error' } })}\n\n`);
        out.push('data: [DONE]\n\n');
      }
      return out;
    },
    finish() {
      return done ? [] : this.push({ type: 'finish', reason: 'stop' });
    },
  };
}
