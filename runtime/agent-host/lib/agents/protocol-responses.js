import { unsupportedTranslation } from './protocol-shared.js';
import { TranslateError, isObj, genId, nowSec, safeParseJsonObj, stringifyArgs, parseDataUri, effortToBudget, extractText, pushMessage, normalizeFinishReason } from './protocol-shared.js';

function normalizeResponsesInputItems(input) {
  if (typeof input === 'string') {
    return [{ type: 'message', role: 'user', content: input }];
  }
  return Array.isArray(input) ? [...input] : [];
}

export function decodeRequest(body, opts = {}) {
  const rawItems = normalizeResponsesInputItems(body.input);
  let expandedItems = rawItems;
  let effectiveInstructions = typeof body.instructions === 'string' ? body.instructions : undefined;

  if (body.previous_response_id && opts.expandPreviousResponse !== false) {
    const prev = opts.responseStore?.get(body.previous_response_id);
    if (!prev) {
      throw new TranslateError(400, 'previous_response_not_found', `previous_response_id "${body.previous_response_id}" not found in gateway history`);
    }
    expandedItems = [...prev.items, ...rawItems];
    if (effectiveInstructions === undefined && prev.instructions !== undefined) {
      effectiveInstructions = prev.instructions;
    }
  }

  const system = [];
  if (effectiveInstructions) system.push(effectiveInstructions);

  const messages = [];
  const callIdToName = new Map();

  for (const item of expandedItems) {
    if (!isObj(item)) continue;
    const type = item.type ?? (item.role ? 'message' : undefined);

    if (!['message','function_call','function_call_output','reasoning'].includes(type))
      unsupportedTranslation('input item ' + type);
    if (type === 'message') {
      if (Array.isArray(item.content)) for (const part of item.content) {
        if (typeof part === 'string') continue;
        if (!['input_text','output_text','text','refusal','input_image'].includes(part?.type) ||
            (part.type === 'input_image' && (!part.image_url || item.role !== 'user')))
          unsupportedTranslation('input block ' + part?.type);
      }
      const role = item.role ?? 'user';
      if (role === 'system' || role === 'developer') {
        const text = extractText(item.content);
        if (text && role === 'system' && messages.length === 0) system.push(text);
      else if (text) messages.push({ role: role, parts: [{ type: 'text', text }] });
        continue;
      }
      const normRole = role === 'assistant' ? 'assistant' : 'user';
      const parts = [];
      if (typeof item.content === 'string') {
        parts.push({ type: 'text', text: item.content });
      } else if (Array.isArray(item.content)) {
        for (const block of item.content) {
          if (typeof block === 'string') {
            parts.push({ type: 'text', text: block });
          } else if (!isObj(block)) {
            continue;
          } else if (block.type === 'input_text' || block.type === 'output_text' || block.type === 'text') {
            parts.push({ type: 'text', text: block.text ?? '' });
          } else if (block.type === 'refusal') {
            parts.push({ type: 'text', text: block.refusal ?? '' });
          } else if (block.type === 'input_image') {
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
      pushMessage(messages, normRole, parts);
      continue;
    }

    if (type === 'function_call') {
      const id = item.call_id || item.id || genId('call');
      const name = item.name || 'tool';
      const argsStr = stringifyArgs(item.arguments);
      callIdToName.set(id, name);
      pushMessage(messages, 'assistant', [{
        type: 'tool_call',
        id,
        name,
        arguments: argsStr,
        argsObj: safeParseJsonObj(argsStr),
      }]);
      continue;
    }

    if (type === 'function_call_output') {
      const id = item.call_id || item.id || '';
      const name = callIdToName.get(id);
      const output = extractText(item.output);
      pushMessage(messages, 'user', [{
        type: 'tool_result',
        id,
        name,
        content: output,
        isError: false,
      }]);
      continue;
    }

    if (type === 'reasoning') {
      const summaryText = Array.isArray(item.summary)
        ? item.summary.map(s => s?.text ?? '').filter(Boolean).join('\n')
        : '';
      if (summaryText) {
        pushMessage(messages, 'assistant', [{ type: 'thinking', text: summaryText }]);
      }
    }
  }

  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const t of body.tools) {
      if (!isObj(t)) continue;
      if (t.type !== 'function') unsupportedTranslation('tool ' + t.type);
      {
        const name = t.name || t.function?.name;
        if (!name) continue;
        tools.push({
          name,
          description: t.description ?? t.function?.description,
          parameters: t.parameters ?? t.function?.parameters ?? { type: 'object', properties: {} },
        });
      }
    }
  }

  let toolChoice;
  if (typeof body.tool_choice === 'string') {
    if (body.tool_choice === 'auto' || body.tool_choice === 'none' || body.tool_choice === 'required') {
      toolChoice = { type: body.tool_choice };
    }
  } else if (isObj(body.tool_choice) && body.tool_choice.type === 'function') {
    const name = body.tool_choice.name || body.tool_choice.function?.name;
    if (name) toolChoice = { type: 'tool', name };
  }

  let reasoning;
  if (isObj(body.reasoning) && typeof body.reasoning.effort === 'string') {
    reasoning = { effort: body.reasoning.effort, budgetTokens: effortToBudget(body.reasoning.effort) };
  }

  return {
    model: opts.model ?? body.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls: typeof body.parallel_tool_calls === 'boolean' ? body.parallel_tool_calls : undefined,
    maxTokens: typeof body.max_output_tokens === 'number' ? body.max_output_tokens : undefined,
    temperature: typeof body.temperature === 'number' ? body.temperature : undefined,
    topP: typeof body.top_p === 'number' ? body.top_p : undefined,
    stopSequences: undefined,
    reasoning,
    stream: Boolean(body.stream),
    _responsesHistory: { instructions: effectiveInstructions, items: expandedItems },
  };
}

export function encodeRequest(ir, opts = {}) {
  const input = [];
  for (const msg of ir.messages) {
    if (msg.role === 'developer' || msg.role === 'system') {
      input.push({ role: msg.role, content: msg.parts[0].text });
      continue;
    }
    if (msg.role === 'user') {
      const toolResults = msg.parts.filter(p => p.type === 'tool_result');
      const otherParts = msg.parts.filter(p => p.type === 'text' || p.type === 'image');
      for (const tr of toolResults) {
        input.push({
          type: 'function_call_output',
          call_id: tr.id,
          output: tr.isError ? `[Error] ${tr.content}` : (tr.content ?? ''),
        });
      }
      if (otherParts.length > 0) {
        input.push({
          type: 'message',
          role: 'user',
          content: otherParts.map(p => (p.type === 'image'
            ? { type: 'input_image', image_url: p.url || `data:${p.mimeType || 'image/png'};base64,${p.data}` }
            : { type: 'input_text', text: p.text })),
        });
      }
    } else {
      const textParts = msg.parts.filter(p => p.type === 'text' && p.text);
      const toolCalls = msg.parts.filter(p => p.type === 'tool_call');
      if (textParts.length > 0) {
        input.push({
          type: 'message',
          role: 'assistant',
          content: textParts.map(p => ({ type: 'output_text', text: p.text })),
        });
      }
      for (const tc of toolCalls) {
        input.push({
          type: 'function_call',
          call_id: tc.id,
          name: tc.name,
          arguments: tc.arguments || '{}',
        });
      }
    }
  }

  const out = {
    model: opts.model ?? ir.model,
    input,
    stream: Boolean(ir.stream),
  };
  if (ir.system.length > 0) out.instructions = ir.system.join('\n\n');
  if (ir.tools.length > 0) {
    out.tools = ir.tools.map(t => ({
      type: 'function',
      name: t.name,
      ...(t.description ? { description: t.description } : {}),
      parameters: t.parameters ?? { type: 'object', properties: {} },
    }));
  }
  if (ir.toolChoice) {
    out.tool_choice = ir.toolChoice.type === 'tool'
      ? { type: 'function', name: ir.toolChoice.name }
      : ir.toolChoice.type;
  }
  if (ir.parallelToolCalls !== undefined) out.parallel_tool_calls = ir.parallelToolCalls;
  if (ir.maxTokens !== undefined) out.max_output_tokens = ir.maxTokens;
  if (ir.temperature !== undefined) out.temperature = ir.temperature;
  if (ir.topP !== undefined) out.top_p = ir.topP;
  if (ir.reasoning?.effort) out.reasoning = { effort: ir.reasoning.effort };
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
  for (const item of Array.isArray(body.output) ? body.output : []) {
    if (!isObj(item)) continue;
    if (item.type === 'reasoning') {
      const s = Array.isArray(item.summary) ? item.summary.map(x => x?.text ?? '').join('') : '';
      out.thinking += s;
    } else if (item.type === 'message') {
      for (const c of Array.isArray(item.content) ? item.content : []) {
        if (c?.type === 'output_text' || c?.type === 'text') out.text += c.text ?? '';
      }
    } else if (item.type === 'function_call') {
      const id = item.call_id || item.id || genId('call');
      const argsStr = stringifyArgs(item.arguments);
      out.toolCalls.push({ id, name: item.name || 'tool', arguments: argsStr, argsObj: safeParseJsonObj(argsStr) });
    }
  }
  out.finishReason = normalizeFinishReason(body.status === 'incomplete' ? 'length' : 'stop', out.toolCalls.length > 0);
  if (isObj(body.usage)) {
    out.usage.inputTokens = body.usage.input_tokens ?? 0;
    out.usage.outputTokens = body.usage.output_tokens ?? 0;
    out.usage.cachedTokens = body.usage.input_tokens_details?.cached_tokens ?? 0;
    out.usage.reasoningTokens = body.usage.output_tokens_details?.reasoning_tokens ?? 0;
  }
  return out;
}

export function encodeResponse(resp, opts = {}) {
  const model = opts.model ?? resp.model;
  const created = nowSec();
  const u = resp.usage;

  const respId = resp.id.startsWith('resp_') ? resp.id : genId('resp');
  const output = [];
  if (resp.thinking) {
    output.push({
      id: genId('rs'),
      type: 'reasoning',
      status: 'completed',
      summary: [{ type: 'summary_text', text: resp.thinking }],
    });
  }
  if (resp.text || (output.length === 0 && resp.toolCalls.length === 0)) {
    output.push({
      id: genId('msg'),
      type: 'message',
      status: 'completed',
      role: 'assistant',
      content: [{ type: 'output_text', text: resp.text, annotations: [] }],
    });
  }
  for (const tc of resp.toolCalls) {
    output.push({
      id: genId('fc'),
      type: 'function_call',
      status: 'completed',
      call_id: tc.id,
      name: tc.name,
      arguments: tc.arguments || '{}',
    });
  }
  opts.onResponsesCompleted?.({ responseId: respId, outputItems: output });
  return {
    id: respId,
    object: 'response',
    created_at: created,
    completed_at: created,
    status: resp.finishReason === 'length' ? 'incomplete' : 'completed',
    model,
    output,
    usage: {
      input_tokens: u.inputTokens,
      output_tokens: u.outputTokens,
      total_tokens: u.inputTokens + u.outputTokens,
      input_tokens_details: { cached_tokens: u.cachedTokens },
      output_tokens_details: { reasoning_tokens: u.reasoningTokens },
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

  const openCalls = new Map();
  return {
    push(frame) {
      const events = [];
      const raw = frame.data.trim();
      if (!raw) return events;
      let ev;
      try { ev = JSON.parse(raw); } catch { return events; }
      const type = ev.type || frame.event;

      if (type === 'response.created' || type === 'response.in_progress') {
        ensureStart(events, ev.response?.id, ev.response?.model);
        return events;
      }
      if (type === 'response.failed' || type === 'error') {
        finished = true;
        const err = ev.response?.error ?? ev.error ?? ev;
        events.push({ type: 'error', message: err.message || 'responses stream failed', code: err.code });
        return events;
      }
      ensureStart(events, ev.response?.id, ev.response?.model);

      if (type === 'response.reasoning_summary_text.delta' && ev.delta) {
        events.push({ type: 'thinking_delta', text: ev.delta });
      } else if (type === 'response.output_text.delta' && ev.delta) {
        events.push({ type: 'text_delta', text: ev.delta });
      } else if (type === 'response.output_item.added' && ev.item?.type === 'function_call') {
        const idx = ev.output_index ?? 0;
        const id = ev.item.call_id || ev.item.id || genId('call');
        hadToolCalls = true;
        openCalls.set(idx, { id, index: idx, sawDelta: false });
        events.push({ type: 'tool_call_start', index: idx, id, name: ev.item.name || 'tool' });
      } else if (type === 'response.function_call_arguments.delta') {
        const idx = ev.output_index ?? 0;
        const state = openCalls.get(idx);
        if (state) state.sawDelta = true;
        events.push({ type: 'tool_call_delta', index: idx, id: state?.id ?? ev.call_id, argumentsDelta: ev.delta ?? '' });
      } else if (type === 'response.output_item.done' && ev.item?.type === 'function_call') {
        const idx = ev.output_index ?? 0;
        const state = openCalls.get(idx);
        const id = state?.id ?? ev.item.call_id ?? ev.item.id ?? genId('call');
        if (!state) {
          hadToolCalls = true;
          events.push({ type: 'tool_call_start', index: idx, id, name: ev.item.name || 'tool' });
        }
        if (!state?.sawDelta && ev.item.arguments) {
          events.push({ type: 'tool_call_delta', index: idx, id, argumentsDelta: ev.item.arguments });
        }
        events.push({ type: 'tool_call_end', index: idx, id });
        openCalls.delete(idx);
      } else if (type === 'response.completed' || type === 'response.incomplete') {
        const u = ev.response?.usage;
        if (isObj(u)) {
          events.push({
            type: 'usage',
            inputTokens: u.input_tokens,
            outputTokens: u.output_tokens,
            cachedTokens: u.input_tokens_details?.cached_tokens ?? 0,
            reasoningTokens: u.output_tokens_details?.reasoning_tokens ?? 0,
          });
        }
        pendingFinishReason = type === 'response.incomplete' ? 'length' : (hadToolCalls ? 'tool_calls' : 'stop');
        events.push(...this.finish());
      }
      return events;
    },
    finish() {
      if (finished || !started) return [];
      finished = true;
      const events = [];
      for (const state of openCalls.values()) {
        events.push({ type: 'tool_call_end', index: state.index, id: state.id });
      }
      openCalls.clear();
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

  let seq = 0;
  const respId = opts.responseId || genId('resp');
  const createdAt = nowSec();
  let started = false;
  let done = false;
  let outputIndex = 0;
  const completedItems = [];
  let activeText = null;
  const openTools = new Map();

  const emit = (type, payload) => `event: ${type}\ndata: ${JSON.stringify({ type, sequence_number: seq++, ...payload })}\n\n`;

  const ensureStarted = out => {
    if (started) return;
    started = true;
    const shell = { id: respId, object: 'response', created_at: createdAt, status: 'in_progress', model, output: [], usage: null };
    out.push(emit('response.created', { response: shell }));
    out.push(emit('response.in_progress', { response: shell }));
  };

  const closeActiveText = out => {
    if (!activeText) return;
    const blk = activeText;
    activeText = null;
    if (blk.kind === 'reasoning') {
      const part = { type: 'summary_text', text: blk.text };
      const item = { id: blk.itemId, type: 'reasoning', status: 'completed', summary: [part] };
      out.push(emit('response.reasoning_summary_text.done', { item_id: blk.itemId, output_index: blk.outputIndex, summary_index: 0, text: blk.text }));
      out.push(emit('response.reasoning_summary_part.done', { item_id: blk.itemId, output_index: blk.outputIndex, summary_index: 0, part }));
      out.push(emit('response.output_item.done', { output_index: blk.outputIndex, item }));
      completedItems.push(item);
    } else {
      const part = { type: 'output_text', text: blk.text, annotations: [] };
      const item = { id: blk.itemId, type: 'message', status: 'completed', role: 'assistant', content: [part] };
      out.push(emit('response.output_text.done', { item_id: blk.itemId, output_index: blk.outputIndex, content_index: 0, text: blk.text }));
      out.push(emit('response.content_part.done', { item_id: blk.itemId, output_index: blk.outputIndex, content_index: 0, part }));
      out.push(emit('response.output_item.done', { output_index: blk.outputIndex, item }));
      completedItems.push(item);
    }
  };

  const closeTool = (key, out) => {
    const tool = openTools.get(key);
    if (!tool) return;
    openTools.delete(key);
    const finalArgs = tool.arguments.trim() ? tool.arguments : '{}';
    const item = {
      id: tool.itemId,
      type: 'function_call',
      status: 'completed',
      call_id: tool.callId,
      name: tool.name,
      arguments: finalArgs,
    };
    out.push(emit('response.function_call_arguments.done', {
      item_id: tool.itemId,
      output_index: tool.outputIndex,
      call_id: tool.callId,
      name: tool.name,
      arguments: finalArgs,
    }));
    out.push(emit('response.output_item.done', { output_index: tool.outputIndex, item }));
    completedItems.push(item);
  };

  const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);

  return {
    push(ev) {
      const out = [];
      if (done) return out;
      if (ev.type === 'start') {
        if (ev.usage) mergeUsage(ev.usage);
        ensureStarted(out);
      } else if (ev.type === 'usage') {
        mergeUsage(ev);
      } else if (ev.type === 'thinking_delta') {
        ensureStarted(out);
        if (activeText?.kind !== 'reasoning') {
          closeActiveText(out);
          const itemId = genId('rs');
          const idx = outputIndex++;
          activeText = { kind: 'reasoning', outputIndex: idx, itemId, text: '' };
          out.push(emit('response.output_item.added', { output_index: idx, item: { id: itemId, type: 'reasoning', status: 'in_progress', summary: [] } }));
          out.push(emit('response.reasoning_summary_part.added', { item_id: itemId, output_index: idx, summary_index: 0, part: { type: 'summary_text', text: '' } }));
        }
        if (ev.text) {
          activeText.text += ev.text;
          out.push(emit('response.reasoning_summary_text.delta', { item_id: activeText.itemId, output_index: activeText.outputIndex, summary_index: 0, delta: ev.text }));
        }
      } else if (ev.type === 'text_delta') {
        ensureStarted(out);
        if (activeText?.kind !== 'message') {
          closeActiveText(out);
          const itemId = genId('msg');
          const idx = outputIndex++;
          activeText = { kind: 'message', outputIndex: idx, itemId, text: '' };
          out.push(emit('response.output_item.added', { output_index: idx, item: { id: itemId, type: 'message', status: 'in_progress', role: 'assistant', content: [] } }));
          out.push(emit('response.content_part.added', { item_id: itemId, output_index: idx, content_index: 0, part: { type: 'output_text', text: '', annotations: [] } }));
        }
        activeText.text += ev.text;
        out.push(emit('response.output_text.delta', { item_id: activeText.itemId, output_index: activeText.outputIndex, content_index: 0, delta: ev.text }));
      } else if (ev.type === 'tool_call_start') {
        ensureStarted(out);
        closeActiveText(out);
        const key = toolKey(ev);
        const itemId = genId('fc');
        const callId = ev.id || genId('call');
        const idx = outputIndex++;
        const tool = { outputIndex: idx, itemId, callId, name: ev.name || 'tool', arguments: '' };
        openTools.set(key, tool);
        out.push(emit('response.output_item.added', {
          output_index: idx,
          item: { id: itemId, type: 'function_call', status: 'in_progress', call_id: callId, name: tool.name, arguments: '' },
        }));
      } else if (ev.type === 'tool_call_delta') {
        const key = toolKey(ev);
        const tool = openTools.get(key) ?? [...openTools.values()].find(t => t.callId === ev.id);
        if (tool && ev.argumentsDelta) {
          tool.arguments += ev.argumentsDelta;
          out.push(emit('response.function_call_arguments.delta', {
            item_id: tool.itemId,
            output_index: tool.outputIndex,
            call_id: tool.callId,
            delta: ev.argumentsDelta,
          }));
        }
      } else if (ev.type === 'tool_call_end') {
        closeTool(toolKey(ev), out);
      } else if (ev.type === 'finish') {
        done = true;
        ensureStarted(out);
        closeActiveText(out);
        for (const key of [...openTools.keys()]) closeTool(key, out);
        const incomplete = ev.reason === 'length';
        opts.onResponsesCompleted?.({ responseId: respId, outputItems: completedItems });
        out.push(emit(incomplete ? 'response.incomplete' : 'response.completed', {
          response: {
            id: respId,
            object: 'response',
            created_at: createdAt,
            completed_at: nowSec(),
            status: incomplete ? 'incomplete' : 'completed',
            model,
            output: completedItems,
            usage: {
              input_tokens: usage.inputTokens,
              output_tokens: usage.outputTokens,
              total_tokens: usage.inputTokens + usage.outputTokens,
              input_tokens_details: { cached_tokens: usage.cachedTokens },
              output_tokens_details: { reasoning_tokens: usage.reasoningTokens },
            },
          },
        }));
      } else if (ev.type === 'error') {
        done = true;
        ensureStarted(out);
        out.push(emit('response.failed', {
          response: {
            id: respId,
            object: 'response',
            created_at: createdAt,
            status: 'failed',
            error: { code: ev.code || 'upstream_error', message: ev.message },
            model,
            output: completedItems,
            usage: null,
          },
        }));
      }
      return out;
    },
    finish() {
      return done ? [] : this.push({ type: 'finish', reason: 'stop' });
    },
  };
}
