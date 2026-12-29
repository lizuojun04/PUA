import { unsupportedTranslation, isObj, genId, nowSec, safeParseJsonObj, effortToBudget, budgetToEffort, extractText, pushMessage, normalizeFinishReason } from './protocol-shared.js';

export function decodeRequest(body, opts = {}) {
  const system = [];
  if (typeof body.system === 'string' && body.system) {
    system.push(body.system);
  } else if (Array.isArray(body.system)) {
    for (const block of body.system) {
      if (typeof block === 'string' && block) system.push(block);
      else if (isObj(block) && block.type === 'text' && typeof block.text === 'string' && block.text) {
        system.push(block.text);
      }
    }
  }

  const messages = [];
  const callIdToName = new Map();

  for (const msg of Array.isArray(body.messages) ? body.messages : []) {
    if (!isObj(msg)) continue;
    const role = msg.role === 'assistant' ? 'assistant' : 'user';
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
        } else if (block.type === 'image' && isObj(block.source)) {
          if (block.source.type === 'base64') {
            parts.push({ type: 'image', mimeType: block.source.media_type || 'image/png', data: block.source.data });
          } else if (block.source.type === 'url' && block.source.url) {
            parts.push({ type: 'image', url: block.source.url });
          }
        } else if (block.type === 'tool_use') {
          const id = block.id || genId('call');
          const name = block.name || 'tool';
          const argsObj = isObj(block.input) ? block.input : safeParseJsonObj(block.input);
          callIdToName.set(id, name);
          parts.push({ type: 'tool_call', id, name, arguments: JSON.stringify(argsObj), argsObj });
        } else if (block.type === 'tool_result') {
          if (Array.isArray(block.content) && block.content.some(part => part?.type !== 'text'))
            unsupportedTranslation('non-text tool result');
          const id = block.tool_use_id || '';
          const name = callIdToName.get(id);
          parts.push({
            type: 'tool_result',
            id,
            name,
            content: extractText(block.content),
            isError: Boolean(block.is_error),
          });
        } else if (block.type !== 'thinking' && block.type !== 'redacted_thinking') {
          unsupportedTranslation('content block ' + block.type);
        }
      }
    }
    pushMessage(messages, role, parts);
  }

  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const t of body.tools) {
      if (!t?.name || !isObj(t.input_schema) || (t.type && t.type !== 'custom')) unsupportedTranslation('tool ' + t?.type);
      tools.push({ name: t.name, description: t.description, parameters: t.input_schema });
    }
  }

  let toolChoice;
  let parallelToolCalls;
  if (isObj(body.tool_choice)) {
    const tc = body.tool_choice;
    if (tc.type === 'auto') toolChoice = { type: 'auto' };
    else if (tc.type === 'any') toolChoice = { type: 'required' };
    else if (tc.type === 'none') toolChoice = { type: 'none' };
    else if (tc.type === 'tool' && tc.name) toolChoice = { type: 'tool', name: tc.name };
    if (tc.disable_parallel_tool_use === true) parallelToolCalls = false;
  }

  let reasoning;
  if (isObj(body.thinking)) {
    if (body.thinking.type === 'enabled') {
      const budgetTokens = typeof body.thinking.budget_tokens === 'number' ? body.thinking.budget_tokens : 8192;
      reasoning = { budgetTokens, effort: budgetToEffort(budgetTokens) };
    } else if (body.thinking.type === 'adaptive') {
      reasoning = { effort: 'medium', budgetTokens: 8192 };
    }
  }

  return {
    model: opts.model ?? body.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls,
    maxTokens: typeof body.max_tokens === 'number' ? body.max_tokens : undefined,
    temperature: typeof body.temperature === 'number' ? body.temperature : undefined,
    topP: typeof body.top_p === 'number' ? body.top_p : undefined,
    stopSequences: Array.isArray(body.stop_sequences) ? body.stop_sequences : undefined,
    reasoning,
    stream: Boolean(body.stream),
  };
}

export function encodeRequest(ir, opts = {}) {
  const messages = [];
  for (const msg of ir.messages) {
    const blocks = [];
    if (msg.role === 'user') {
      for (const p of msg.parts) {
        if (p.type === 'tool_result') {
          blocks.push({
            type: 'tool_result',
            tool_use_id: p.id,
            content: p.content ?? '',
            ...(p.isError ? { is_error: true } : {}),
          });
        }
      }
      for (const p of msg.parts) {
        if (p.type === 'text' && (p.text || blocks.length === 0 && msg.parts.length === 1)) {
          blocks.push({ type: 'text', text: p.text || ' ' });
        } else if (p.type === 'image') {
          if (p.data) {
            blocks.push({ type: 'image', source: { type: 'base64', media_type: p.mimeType || 'image/png', data: p.data } });
          } else if (p.url) {
            blocks.push({ type: 'image', source: { type: 'url', url: p.url } });
          }
        }
      }
    } else {
      for (const p of msg.parts) {
        if (p.type === 'text' && p.text) {
          blocks.push({ type: 'text', text: p.text });
        } else if (p.type === 'tool_call') {
          blocks.push({
            type: 'tool_use',
            id: p.id,
            name: p.name,
            input: isObj(p.argsObj) ? p.argsObj : safeParseJsonObj(p.arguments),
          });
        }
      }
    }
    if (blocks.length === 0) continue;
    const prev = messages[messages.length - 1];
    if (prev && prev.role === msg.role) prev.content.push(...blocks);
    else messages.push({ role: msg.role, content: blocks });
  }

  let maxTokens = ir.maxTokens ?? 8192;
  const out = {
    model: opts.model ?? ir.model,
    max_tokens: maxTokens,
    messages,
    stream: Boolean(ir.stream),
  };

  if (ir.system.length > 0) out.system = ir.system.join('\n\n');
  if (ir.tools.length > 0) {
    out.tools = ir.tools.map(t => ({
      name: t.name,
      ...(t.description ? { description: t.description } : {}),
      input_schema: isObj(t.parameters) ? t.parameters : { type: 'object', properties: {} },
    }));
  }
  if (ir.toolChoice) {
    let tc;
    if (ir.toolChoice.type === 'auto') tc = { type: 'auto' };
    else if (ir.toolChoice.type === 'none') tc = { type: 'none' };
    else if (ir.toolChoice.type === 'required') tc = { type: 'any' };
    else if (ir.toolChoice.type === 'tool') tc = { type: 'tool', name: ir.toolChoice.name };
    if (tc) {
      if (ir.parallelToolCalls === false && tc.type !== 'none') tc.disable_parallel_tool_use = true;
      out.tool_choice = tc;
    }
  } else if (ir.parallelToolCalls === false && ir.tools.length > 0) {
    out.tool_choice = { type: 'auto', disable_parallel_tool_use: true };
  }

  if (ir.reasoning) {
    const budget = Math.max(1024, ir.reasoning.budgetTokens ?? effortToBudget(ir.reasoning.effort));
    if (maxTokens <= budget) maxTokens = budget + 4096;
    out.max_tokens = maxTokens;
    out.thinking = { type: 'enabled', budget_tokens: budget };
  } else {
    if (ir.temperature !== undefined) out.temperature = ir.temperature;
    if (ir.topP !== undefined) out.top_p = ir.topP;
  }

  if (ir.stopSequences?.length) out.stop_sequences = ir.stopSequences;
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
  for (const block of Array.isArray(body.content) ? body.content : []) {
    if (!isObj(block)) continue;
    if (block.type === 'thinking') {
      out.thinking += block.thinking ?? '';
      if (block.signature) out.thinkingSignature = block.signature;
    } else if (block.type === 'text') {
      out.text += block.text ?? '';
    } else if (block.type === 'tool_use') {
      const id = block.id || genId('call');
      const argsObj = isObj(block.input) ? block.input : safeParseJsonObj(block.input);
      out.toolCalls.push({ id, name: block.name || 'tool', arguments: JSON.stringify(argsObj), argsObj });
    }
  }
  out.finishReason = normalizeFinishReason(body.stop_reason, out.toolCalls.length > 0);
  if (isObj(body.usage)) {
    out.usage.inputTokens = body.usage.input_tokens ?? 0;
    out.usage.outputTokens = body.usage.output_tokens ?? 0;
    out.usage.cachedTokens = body.usage.cache_read_input_tokens ?? 0;
  }
  return out;
}

export function encodeResponse(resp, opts = {}) {
  const model = opts.model ?? resp.model;
  const created = nowSec();
  const u = resp.usage;

  const content = [];
  if (resp.thinking) {
    content.push({ type: 'thinking', thinking: resp.thinking, signature: resp.thinkingSignature || '' });
  }
  if (resp.text || (content.length === 0 && resp.toolCalls.length === 0)) {
    content.push({ type: 'text', text: resp.text });
  }
  for (const tc of resp.toolCalls) {
    content.push({ type: 'tool_use', id: tc.id, name: tc.name, input: tc.argsObj });
  }
  const stopReason = resp.toolCalls.length > 0 ? 'tool_use'
    : resp.finishReason === 'length' ? 'max_tokens' : 'end_turn';
  return {
    id: resp.id.startsWith('msg_') ? resp.id : genId('msg'),
    type: 'message',
    role: 'assistant',
    model,
    content,
    stop_reason: stopReason,
    stop_sequence: null,
    usage: {
      input_tokens: u.inputTokens,
      output_tokens: u.outputTokens,
      cache_creation_input_tokens: 0,
      cache_read_input_tokens: u.cachedTokens,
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

  const blocks = new Map();
  return {
    push(frame) {
      const events = [];
      const raw = frame.data.trim();
      if (!raw) return events;
      let ev;
      try { ev = JSON.parse(raw); } catch { return events; }
      const type = ev.type || frame.event;
      if (type === 'ping') return events;
      if (type === 'error') {
        finished = true;
        events.push({ type: 'error', message: ev.error?.message || 'anthropic stream error', code: ev.error?.type });
        return events;
      }
      if (type === 'message_start') {
        const msg = ev.message ?? {};
        const u = msg.usage ?? {};
        ensureStart(events, msg.id, msg.model, {
          inputTokens: u.input_tokens ?? 0,
          cachedTokens: u.cache_read_input_tokens ?? 0,
        });
        if (u.input_tokens !== undefined) {
          events.push({ type: 'usage', inputTokens: u.input_tokens, cachedTokens: u.cache_read_input_tokens ?? 0 });
        }
        return events;
      }
      ensureStart(events, undefined, opts.model);
      if (type === 'content_block_start') {
        const idx = ev.index ?? 0;
        const blk = ev.content_block ?? {};
        if (blk.type === 'tool_use') {
          const id = blk.id || genId('call');
          blocks.set(idx, { type: 'tool_use', id });
          hadToolCalls = true;
          events.push({ type: 'tool_call_start', index: idx, id, name: blk.name || 'tool' });
          if (isObj(blk.input) && Object.keys(blk.input).length > 0) {
            events.push({ type: 'tool_call_delta', index: idx, id, argumentsDelta: JSON.stringify(blk.input) });
          }
        } else if (blk.type === 'thinking') {
          blocks.set(idx, { type: 'thinking' });
          if (blk.thinking) events.push({ type: 'thinking_delta', text: blk.thinking });
        } else if (blk.type === 'text') {
          blocks.set(idx, { type: 'text' });
          if (blk.text) events.push({ type: 'text_delta', text: blk.text });
        }
      } else if (type === 'content_block_delta') {
        const idx = ev.index ?? 0;
        const delta = ev.delta ?? {};
        if (delta.type === 'text_delta' && delta.text) {
          events.push({ type: 'text_delta', text: delta.text });
        } else if (delta.type === 'thinking_delta' && delta.thinking) {
          events.push({ type: 'thinking_delta', text: delta.thinking });
        } else if (delta.type === 'signature_delta' && delta.signature) {
          events.push({ type: 'thinking_delta', text: '', signature: delta.signature });
        } else if (delta.type === 'input_json_delta' && delta.partial_json !== undefined) {
          const blk = blocks.get(idx);
          events.push({ type: 'tool_call_delta', index: idx, id: blk?.id, argumentsDelta: delta.partial_json });
        }
      } else if (type === 'content_block_stop') {
        const idx = ev.index ?? 0;
        const blk = blocks.get(idx);
        if (blk?.type === 'tool_use') {
          events.push({ type: 'tool_call_end', index: idx, id: blk.id });
        }
        blocks.delete(idx);
      } else if (type === 'message_delta') {
        if (isObj(ev.usage)) {
          events.push({
            type: 'usage',
            ...(ev.usage.input_tokens !== undefined ? { inputTokens: ev.usage.input_tokens } : {}),
            outputTokens: ev.usage.output_tokens,
          });
        }
        if (ev.delta?.stop_reason) {
          pendingFinishReason = normalizeFinishReason(ev.delta.stop_reason, hadToolCalls);
        }
      } else if (type === 'message_stop') {
        return this.finish();
      }
      return events;
    },
    finish() {
      if (finished || !started) return [];
      finished = true;
      return [{ type: 'finish', reason: normalizeFinishReason(pendingFinishReason ?? 'stop', hadToolCalls) }];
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

  const msgId = genId('msg');
  let started = false;
  let done = false;
  let blockIndex = 0;
  let activeBlock = null;
  let hasToolUse = false;
  const pendingTools = new Map();

  const emit = (type, payload) => `event: ${type}\ndata: ${JSON.stringify({ type, ...payload })}\n\n`;

  const ensureStarted = out => {
    if (started) return;
    started = true;
    out.push(emit('message_start', {
      message: {
        id: msgId,
        type: 'message',
        role: 'assistant',
        model,
        content: [],
        stop_reason: null,
        stop_sequence: null,
        usage: {
          input_tokens: usage.inputTokens,
          output_tokens: 0,
          cache_creation_input_tokens: 0,
          cache_read_input_tokens: usage.cachedTokens,
        },
      },
    }));
  };

  const flushPendingTools = out => {
    if (activeBlock !== null) return;
    for (const [key, queued] of [...pendingTools]) {
      if (!queued.ended) continue;
      pendingTools.delete(key);
      const idx = blockIndex++;
      out.push(emit('content_block_start', { index: idx, content_block: { type: 'tool_use', id: queued.id, name: queued.name, input: {} } }));
      const joined = queued.chunks.join('');
      out.push(emit('content_block_delta', { index: idx, delta: { type: 'input_json_delta', partial_json: joined || '{}' } }));
      out.push(emit('content_block_stop', { index: idx }));
    }
  };

  const closeActive = out => {
    if (!activeBlock) return;
    const blk = activeBlock;
    activeBlock = null;
    if (blk.kind === 'thinking') {
      out.push(emit('content_block_delta', { index: blk.index, delta: { type: 'signature_delta', signature: blk.signature || '' } }));
    } else if (blk.kind === 'tool_use' && !blk.sawArgs) {
      out.push(emit('content_block_delta', { index: blk.index, delta: { type: 'input_json_delta', partial_json: '{}' } }));
    }
    out.push(emit('content_block_stop', { index: blk.index }));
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
        if (activeBlock?.kind !== 'thinking') {
          closeActive(out);
          flushPendingTools(out);
          const idx = blockIndex++;
          activeBlock = { kind: 'thinking', index: idx, signature: '' };
          out.push(emit('content_block_start', { index: idx, content_block: { type: 'thinking', thinking: '' } }));
        }
        if (ev.signature) activeBlock.signature = ev.signature;
        if (ev.text) {
          out.push(emit('content_block_delta', { index: activeBlock.index, delta: { type: 'thinking_delta', thinking: ev.text } }));
        }
      } else if (ev.type === 'text_delta') {
        ensureStarted(out);
        if (activeBlock?.kind !== 'text') {
          closeActive(out);
          flushPendingTools(out);
          const idx = blockIndex++;
          activeBlock = { kind: 'text', index: idx };
          out.push(emit('content_block_start', { index: idx, content_block: { type: 'text', text: '' } }));
        }
        out.push(emit('content_block_delta', { index: activeBlock.index, delta: { type: 'text_delta', text: ev.text } }));
      } else if (ev.type === 'tool_call_start') {
        ensureStarted(out);
        hasToolUse = true;
        const key = toolKey(ev);
        const id = ev.id || genId('toolu');
        const name = ev.name || 'tool';
        if (activeBlock?.kind === 'tool_use') {
          pendingTools.set(key, { id, name, chunks: [], ended: false });
        } else {
          closeActive(out);
          flushPendingTools(out);
          const idx = blockIndex++;
          activeBlock = { kind: 'tool_use', index: idx, key, id, name, sawArgs: false };
          out.push(emit('content_block_start', { index: idx, content_block: { type: 'tool_use', id, name, input: {} } }));
        }
      } else if (ev.type === 'tool_call_delta') {
        const key = toolKey(ev);
        if (activeBlock?.kind === 'tool_use' && (activeBlock.key === key || activeBlock.id === ev.id)) {
          if (ev.argumentsDelta) {
            activeBlock.sawArgs = true;
            out.push(emit('content_block_delta', { index: activeBlock.index, delta: { type: 'input_json_delta', partial_json: ev.argumentsDelta } }));
          }
        } else if (pendingTools.has(key)) {
          if (ev.argumentsDelta) pendingTools.get(key).chunks.push(ev.argumentsDelta);
        }
      } else if (ev.type === 'tool_call_end') {
        const key = toolKey(ev);
        if (activeBlock?.kind === 'tool_use' && (activeBlock.key === key || activeBlock.id === ev.id)) {
          closeActive(out);
          flushPendingTools(out);
        } else if (pendingTools.has(key)) {
          pendingTools.get(key).ended = true;
          flushPendingTools(out);
        }
      } else if (ev.type === 'finish') {
        done = true;
        ensureStarted(out);
        closeActive(out);
        for (const pq of pendingTools.values()) pq.ended = true;
        flushPendingTools(out);
        const stopReason = hasToolUse ? 'tool_use'
          : ev.reason === 'length' ? 'max_tokens' : 'end_turn';
        out.push(emit('message_delta', { delta: { stop_reason: stopReason, stop_sequence: null }, usage: { output_tokens: usage.outputTokens } }));
        out.push(emit('message_stop', {}));
      } else if (ev.type === 'error') {
        done = true;
        out.push(emit('error', { error: { type: ev.code || 'api_error', message: ev.message } }));
      }
      return out;
    },
    finish() {
      return done ? [] : this.push({ type: 'finish', reason: 'stop' });
    },
  };
}
