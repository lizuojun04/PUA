import { unsupportedTranslation, isObj, genId, nowSec, safeParseJsonObj, effortToBudget, budgetToEffort, pushMessage, normalizeFinishReason } from './protocol-shared.js';

const GEMINI_STRIP_KEYS = new Set([
  '$schema', '$id', '$comment', '$defs', 'definitions',
  'additionalProperties', 'const', 'default', 'examples',
  'exclusiveMinimum', 'exclusiveMaximum', 'propertyNames',
  'patternProperties', 'minProperties', 'maxProperties',
  'uniqueItems', 'contentMediaType', 'contentEncoding',
]);

export function sanitizeGeminiSchema(schema) {
  if (!isObj(schema)) return { type: 'object', properties: {} };
  const out = {};
  if (schema.const !== undefined && schema.enum === undefined
    && (typeof schema.const === 'string' || typeof schema.const === 'number' || typeof schema.const === 'boolean')) {
    out.enum = [schema.const];
  }
  for (const [key, value] of Object.entries(schema)) {
    if (GEMINI_STRIP_KEYS.has(key) || value === undefined) continue;
    if (key === 'type' && Array.isArray(value)) {
      const nonNull = value.filter(t => t !== 'null');
      out.type = nonNull[0] ?? 'string';
      if (value.includes('null')) out.nullable = true;
      continue;
    }
    if ((key === 'anyOf' || key === 'oneOf') && Array.isArray(value)) {
      const nonNull = value.filter(v => !(isObj(v) && v.type === 'null'));
      if (nonNull.length === 1 && value.length > 1) {
        Object.assign(out, sanitizeGeminiSchema(nonNull[0]), { nullable: true });
      } else {
        out[key] = nonNull.map(v => sanitizeGeminiSchema(v));
      }
      continue;
    }
    if (key === 'properties' && isObj(value)) {
      const props = {};
      for (const [pk, pv] of Object.entries(value)) props[pk] = sanitizeGeminiSchema(pv);
      out.properties = props;
      continue;
    }
    if (key === 'items') {
      out.items = Array.isArray(value) ? sanitizeGeminiSchema(value[0]) : sanitizeGeminiSchema(value);
      continue;
    }
    if (key === 'allOf' && Array.isArray(value)) {
      out.allOf = value.map(v => sanitizeGeminiSchema(v));
      continue;
    }
    out[key] = value;
  }
  if (out.required && Array.isArray(out.required) && isObj(out.properties)) {
    out.required = out.required.filter(k => Object.hasOwn(out.properties, k));
    if (out.required.length === 0) delete out.required;
  }
  if (!out.type && out.properties) out.type = 'object';
  return out;
}


export function decodeRequest(body, opts = {}) {
  const system = [];
  const sysInstr = body.systemInstruction ?? body.system_instruction;
  if (isObj(sysInstr) && Array.isArray(sysInstr.parts)) {
    const text = sysInstr.parts.map(p => (typeof p?.text === 'string' ? p.text : '')).filter(Boolean).join('\n');
    if (text) system.push(text);
  }

  const messages = [];
  const callQueueByName = new Map();

  for (const content of Array.isArray(body.contents) ? body.contents : []) {
    if (!isObj(content)) continue;
    const role = content.role === 'model' ? 'assistant' : 'user';
    const parts = [];
    for (const part of Array.isArray(content.parts) ? content.parts : []) {
      if (!isObj(part)) continue;
      if (part.thought === true) continue;
      if (part.fileData || part.file_data || part.executableCode || part.codeExecutionResult) unsupportedTranslation('Gemini file or execution data');
      if (typeof part.text === 'string') {
        parts.push({ type: 'text', text: part.text });
      } else if (isObj(part.inlineData ?? part.inline_data)) {
        const inline = part.inlineData ?? part.inline_data;
        if (!(inline.mimeType ?? inline.mime_type)?.startsWith('image/')) unsupportedTranslation('non-image inline data');
        parts.push({ type: 'image', mimeType: inline.mimeType ?? inline.mime_type ?? 'image/png', data: inline.data });
      } else if (isObj(part.functionCall)) {
        const fc = part.functionCall;
        const id = fc.id || genId('call');
        const name = fc.name || 'tool';
        const argsObj = isObj(fc.args) ? fc.args : {};
        const sig = part.thoughtSignature ?? part.thought_signature;
        const queue = callQueueByName.get(name) ?? [];
        queue.push(id);
        callQueueByName.set(name, queue);
        parts.push({
          type: 'tool_call',
          id,
          name,
          arguments: JSON.stringify(argsObj),
          argsObj,
          ...(sig ? { thoughtSignature: sig } : {}),
        });
      } else if (isObj(part.functionResponse)) {
        const fr = part.functionResponse;
        const name = fr.name || 'tool';
        let id = fr.id;
        if (!id) {
          const queue = callQueueByName.get(name);
          id = queue?.shift() || genId('call');
        }
        const resp = fr.response;
        let isError = false;
        let text = '';
        if (isObj(resp)) {
          if (resp.error !== undefined) {
            isError = true;
            text = typeof resp.error === 'string' ? resp.error : JSON.stringify(resp.error);
          } else if (resp.result !== undefined) {
            text = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
          } else {
            text = JSON.stringify(resp);
          }
        } else if (resp !== undefined) {
          text = String(resp);
        }
        parts.push({ type: 'tool_result', id, name, content: text, isError });
      }
    }
    pushMessage(messages, role, parts);
  }

  const tools = [];
  if (Array.isArray(body.tools)) {
    for (const toolGroup of body.tools) {
      if (Object.keys(toolGroup ?? {}).some(key => !['functionDeclarations','function_declarations'].includes(key)))
        unsupportedTranslation('Gemini built-in tool');
      const decls = toolGroup?.functionDeclarations ?? toolGroup?.function_declarations;
      if (!Array.isArray(decls)) continue;
      for (const decl of decls) {
        if (!isObj(decl) || !decl.name) continue;
        tools.push({
          name: decl.name,
          description: decl.description,
          parameters: decl.parametersJsonSchema ?? decl.parameters ?? { type: 'object', properties: {} },
        });
      }
    }
  }

  let toolChoice;
  const fcc = body.toolConfig?.functionCallingConfig ?? body.tool_config?.function_calling_config;
  if (isObj(fcc)) {
    const mode = String(fcc.mode || '').toUpperCase();
    const allowed = fcc.allowedFunctionNames ?? fcc.allowed_function_names;
    if (mode === 'AUTO') toolChoice = { type: 'auto' };
    else if (mode === 'NONE') toolChoice = { type: 'none' };
    else if (mode === 'ANY') {
      toolChoice = Array.isArray(allowed) && allowed.length === 1
        ? { type: 'tool', name: allowed[0] }
        : { type: 'required' };
    }
  }

  const genCfg = body.generationConfig ?? body.generation_config ?? {};
  const thinkCfg = genCfg.thinkingConfig ?? genCfg.thinking_config;
  let reasoning;
  if (isObj(thinkCfg) && typeof thinkCfg.thinkingBudget === 'number' && thinkCfg.thinkingBudget > 0) {
    reasoning = { budgetTokens: thinkCfg.thinkingBudget, effort: budgetToEffort(thinkCfg.thinkingBudget) };
  }

  return {
    model: opts.model ?? '',
    system,
    messages,
    tools,
    toolChoice,
    parallelToolCalls: undefined,
    maxTokens: typeof genCfg.maxOutputTokens === 'number' ? genCfg.maxOutputTokens : undefined,
    temperature: typeof genCfg.temperature === 'number' ? genCfg.temperature : undefined,
    topP: typeof genCfg.topP === 'number' ? genCfg.topP : undefined,
    stopSequences: Array.isArray(genCfg.stopSequences) ? genCfg.stopSequences : undefined,
    reasoning,
    stream: Boolean(opts.stream),
  };
}

export function encodeRequest(ir, opts = {}) {
  const sigStore = opts.thoughtSignatureStore;
  const callIdToName = new Map();
  for (const msg of ir.messages) {
    for (const p of msg.parts) {
      if (p.type === 'tool_call' && p.id && p.name) callIdToName.set(p.id, p.name);
    }
  }

  const contents = [];
  for (const msg of ir.messages) {
    const role = msg.role === 'assistant' ? 'model' : 'user';
    const parts = [];
    for (const p of msg.parts) {
      if (p.type === 'text' && p.text) {
        parts.push({ text: p.text });
      } else if (p.type === 'image') {
        if (p.data) {
          parts.push({ inlineData: { mimeType: p.mimeType || 'image/png', data: p.data } });
        } else if (p.url) {
          parts.push({ text: `[image: ${p.url}]` });
        }
      } else if (p.type === 'tool_call') {
        const sig = p.thoughtSignature ?? sigStore?.get(p.id);
        parts.push({
          functionCall: {
            ...(p.id ? { id: p.id } : {}),
            name: p.name,
            args: isObj(p.argsObj) ? p.argsObj : safeParseJsonObj(p.arguments),
          },
          ...(sig ? { thoughtSignature: sig } : {}),
        });
      } else if (p.type === 'tool_result') {
        const name = p.name || callIdToName.get(p.id) || 'tool';
        parts.push({
          functionResponse: {
            ...(p.id ? { id: p.id } : {}),
            name,
            response: p.isError ? { error: p.content ?? '' } : { result: p.content ?? '' },
          },
        });
      }
    }
    if (parts.length === 0) continue;
    const prev = contents[contents.length - 1];
    if (prev && prev.role === role) prev.parts.push(...parts);
    else contents.push({ role, parts });
  }

  const out = { contents };
  if (ir.system.length > 0) {
    out.systemInstruction = { parts: [{ text: ir.system.join('\n\n') }] };
  }
  if (ir.tools.length > 0) {
    out.tools = [{
      functionDeclarations: ir.tools.map(t => ({
        name: t.name,
        ...(t.description ? { description: t.description } : {}),
        parameters: sanitizeGeminiSchema(t.parameters),
      })),
    }];
  }
  if (ir.toolChoice) {
    const cfg = {};
    if (ir.toolChoice.type === 'auto') cfg.mode = 'AUTO';
    else if (ir.toolChoice.type === 'none') cfg.mode = 'NONE';
    else if (ir.toolChoice.type === 'required') cfg.mode = 'ANY';
    else if (ir.toolChoice.type === 'tool') {
      cfg.mode = 'ANY';
      cfg.allowedFunctionNames = [ir.toolChoice.name];
    }
    out.toolConfig = { functionCallingConfig: cfg };
  }

  const genCfg = {};
  if (ir.maxTokens !== undefined) genCfg.maxOutputTokens = ir.maxTokens;
  if (ir.temperature !== undefined) genCfg.temperature = ir.temperature;
  if (ir.topP !== undefined) genCfg.topP = ir.topP;
  if (ir.stopSequences?.length) genCfg.stopSequences = ir.stopSequences;
  if (ir.reasoning) {
    genCfg.thinkingConfig = {
      thinkingBudget: ir.reasoning.budgetTokens ?? effortToBudget(ir.reasoning.effort),
      includeThoughts: true,
    };
  }
  if (Object.keys(genCfg).length > 0) out.generationConfig = genCfg;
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

  out.id = body.responseId || out.id;
  out.model = body.modelVersion || out.model;
  const cand = body.candidates?.[0];
  for (const part of Array.isArray(cand?.content?.parts) ? cand.content.parts : []) {
    if (!isObj(part)) continue;
    const sig = part.thoughtSignature ?? part.thought_signature;
    if (part.thought === true) {
      out.thinking += part.text ?? '';
      if (sig) out.thinkingSignature = sig;
    } else if (typeof part.text === 'string') {
      out.text += part.text;
    } else if (isObj(part.functionCall)) {
      const id = part.functionCall.id || genId('call');
      const argsObj = isObj(part.functionCall.args) ? part.functionCall.args : {};
      if (sig && sigStore) sigStore.set(id, sig);
      out.toolCalls.push({
        id,
        name: part.functionCall.name || 'tool',
        arguments: JSON.stringify(argsObj),
        argsObj,
        ...(sig ? { thoughtSignature: sig } : {}),
      });
    }
  }
  out.finishReason = normalizeFinishReason(cand?.finishReason, out.toolCalls.length > 0);
  const u = body.usageMetadata;
  if (isObj(u)) {
    out.usage.inputTokens = u.promptTokenCount ?? 0;
    out.usage.outputTokens = u.candidatesTokenCount ?? Math.max(0, (u.totalTokenCount ?? 0) - (u.promptTokenCount ?? 0));
    out.usage.cachedTokens = u.cachedContentTokenCount ?? 0;
    out.usage.reasoningTokens = u.thoughtsTokenCount ?? 0;
  }
  return out;
}

export function encodeResponse(resp, opts = {}) {
  const model = opts.model ?? resp.model;
  const created = nowSec();
  const u = resp.usage;

  const parts = [];
  if (resp.thinking) {
    parts.push({ text: resp.thinking, thought: true, ...(resp.thinkingSignature ? { thoughtSignature: resp.thinkingSignature } : {}) });
  }
  if (resp.text) parts.push({ text: resp.text });
  for (const tc of resp.toolCalls) {
    parts.push({
      functionCall: { id: tc.id, name: tc.name, args: tc.argsObj },
      ...(tc.thoughtSignature ? { thoughtSignature: tc.thoughtSignature } : {}),
    });
  }
  if (parts.length === 0) parts.push({ text: '' });
  const finishReason = resp.finishReason === 'length' ? 'MAX_TOKENS'
    : resp.finishReason === 'content_filter' ? 'SAFETY' : 'STOP';
  return {
    candidates: [{ index: 0, content: { role: 'model', parts }, finishReason }],
    usageMetadata: {
      promptTokenCount: u.inputTokens,
      candidatesTokenCount: u.outputTokens,
      totalTokenCount: u.inputTokens + u.outputTokens,
      ...(u.reasoningTokens ? { thoughtsTokenCount: u.reasoningTokens } : {}),
    },
    modelVersion: model,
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

  let toolSeq = 0;
  return {
    push(frame) {
      const events = [];
      const raw = frame.data.trim();
      if (!raw) return events;
      let chunk;
      try { chunk = JSON.parse(raw); } catch { return events; }
      if (isObj(chunk.error)) {
        finished = true;
        events.push({ type: 'error', message: chunk.error.message || JSON.stringify(chunk.error), code: String(chunk.error.status || chunk.error.code || 'gemini_error') });
        return events;
      }
      ensureStart(events, chunk.responseId, chunk.modelVersion || opts.model);
      if (isObj(chunk.usageMetadata)) {
        const u = chunk.usageMetadata;
        events.push({
          type: 'usage',
          inputTokens: u.promptTokenCount,
          outputTokens: u.candidatesTokenCount ?? Math.max(0, (u.totalTokenCount ?? 0) - (u.promptTokenCount ?? 0)),
          cachedTokens: u.cachedContentTokenCount ?? 0,
          reasoningTokens: u.thoughtsTokenCount ?? 0,
        });
      }
      const cand = chunk.candidates?.[0];
      if (cand) {
        for (const part of Array.isArray(cand.content?.parts) ? cand.content.parts : []) {
          if (!isObj(part)) continue;
          const sig = part.thoughtSignature ?? part.thought_signature;
          if (part.thought === true) {
            if (part.text || sig) events.push({ type: 'thinking_delta', text: part.text ?? '', ...(sig ? { signature: sig } : {}) });
          } else if (typeof part.text === 'string' && part.text.length > 0) {
            events.push({ type: 'text_delta', text: part.text });
          } else if (isObj(part.functionCall)) {
            const id = part.functionCall.id || genId('call');
            if (sig && sigStore) sigStore.set(id, sig);
            const idx = toolSeq++;
            hadToolCalls = true;
            events.push({ type: 'tool_call_start', index: idx, id, name: part.functionCall.name || 'tool', ...(sig ? { thoughtSignature: sig } : {}) });
            events.push({ type: 'tool_call_delta', index: idx, id, argumentsDelta: JSON.stringify(part.functionCall.args ?? {}) });
            events.push({ type: 'tool_call_end', index: idx, id });
          }
        }
        if (cand.finishReason) {
          pendingFinishReason = normalizeFinishReason(cand.finishReason, hadToolCalls);
        }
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

  let done = false;
  const openTools = new Map();
  const toolKey = ev => (ev.index !== undefined ? `i:${ev.index}` : `id:${ev.id}`);
  const frame = obj => `data: ${JSON.stringify(obj)}\n\n`;

  const flushTool = (key, out) => {
    const t = openTools.get(key);
    if (!t) return;
    openTools.delete(key);
    out.push(frame({
      candidates: [{
        index: 0,
        content: {
          role: 'model',
          parts: [{
            functionCall: { id: t.id, name: t.name, args: safeParseJsonObj(t.arguments) },
            ...(t.thoughtSignature ? { thoughtSignature: t.thoughtSignature } : {}),
          }],
        },
      }],
      modelVersion: model,
    }));
  };

  return {
    push(ev) {
      const out = [];
      if (done) return out;
      if (ev.type === 'start') {
        if (ev.usage) mergeUsage(ev.usage);
      } else if (ev.type === 'usage') {
        mergeUsage(ev);
      } else if (ev.type === 'thinking_delta' && ev.text) {
        out.push(frame({
          candidates: [{
            index: 0,
            content: {
              role: 'model',
              parts: [{ text: ev.text, thought: true, ...(ev.signature ? { thoughtSignature: ev.signature } : {}) }],
            },
          }],
          modelVersion: model,
        }));
      } else if (ev.type === 'text_delta' && ev.text) {
        out.push(frame({
          candidates: [{ index: 0, content: { role: 'model', parts: [{ text: ev.text }] } }],
          modelVersion: model,
        }));
      } else if (ev.type === 'tool_call_start') {
        openTools.set(toolKey(ev), { id: ev.id || genId('call'), name: ev.name || 'tool', arguments: '', thoughtSignature: ev.thoughtSignature });
      } else if (ev.type === 'tool_call_delta') {
        const t = openTools.get(toolKey(ev));
        if (t && ev.argumentsDelta) t.arguments += ev.argumentsDelta;
      } else if (ev.type === 'tool_call_end') {
        flushTool(toolKey(ev), out);
      } else if (ev.type === 'finish') {
        done = true;
        for (const key of [...openTools.keys()]) flushTool(key, out);
        const finishReason = ev.reason === 'length' ? 'MAX_TOKENS'
          : ev.reason === 'content_filter' ? 'SAFETY' : 'STOP';
        out.push(frame({
          candidates: [{ index: 0, content: { role: 'model', parts: [] }, finishReason }],
          usageMetadata: {
            promptTokenCount: usage.inputTokens,
            candidatesTokenCount: usage.outputTokens,
            totalTokenCount: usage.inputTokens + usage.outputTokens,
            ...(usage.reasoningTokens ? { thoughtsTokenCount: usage.reasoningTokens } : {}),
          },
          modelVersion: model,
        }));
      } else if (ev.type === 'error') {
        done = true;
        out.push(frame({ error: { code: 502, message: ev.message, status: 'INTERNAL' } }));
      }
      return out;
    },
    finish() {
      return done ? [] : this.push({ type: 'finish', reason: 'stop' });
    },
  };
}
