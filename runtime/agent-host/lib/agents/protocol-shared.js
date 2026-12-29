import { randomBytes } from 'node:crypto';

export class TranslateError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function createLruCache(maxSize = 500) {
  const map = new Map();
  return {
    get(key) {
      if (!map.has(key)) return undefined;
      const value = map.get(key);
      map.delete(key);
      map.set(key, value);
      return value;
    },
    set(key, value) {
      if (map.has(key)) map.delete(key);
      else if (map.size >= maxSize) {
        const oldest = map.keys().next().value;
        map.delete(oldest);
      }
      map.set(key, value);
    },
    has(key) { return map.has(key); },
    delete(key) { return map.delete(key); },
    clear() { map.clear(); },
    get size() { return map.size; },
  };
}

export const isObj = v => typeof v === 'object' && v !== null && !Array.isArray(v);
export const genId = prefix => `${prefix}_${randomBytes(8).toString('hex')}`;
export const nowSec = () => Math.floor(Date.now() / 1000);

export function safeParseJsonObj(raw) {
  if (isObj(raw)) return raw;
  if (typeof raw !== 'string' || !raw.trim()) return {};
  try {
    const parsed = JSON.parse(raw);
    return isObj(parsed) ? parsed : { value: parsed };
  } catch {
    return {};
  }
}

export function stringifyArgs(args) {
  if (typeof args === 'string') return args.trim() ? args : '{}';
  if (args === undefined || args === null) return '{}';
  return JSON.stringify(args);
}

export function parseDataUri(url) {
  if (typeof url !== 'string') return null;
  const match = /^data:([^;,]+);base64,(.*)$/is.exec(url);
  if (!match) return null;
  return { mimeType: match[1].trim() || 'image/png', data: match[2] };
}

export function effortToBudget(effort) {
  switch (effort) {
    case 'minimal':
    case 'low': return 2048;
    case 'high':
    case 'xhigh': return 16384;
    default: return 8192;
  }
}

export function budgetToEffort(budget) {
  if (typeof budget !== 'number' || !Number.isFinite(budget)) return 'medium';
  if (budget <= 4096) return 'low';
  if (budget <= 12288) return 'medium';
  return 'high';
}

export function extractText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return content == null ? '' : JSON.stringify(content);
  return content.map(part => {
    if (typeof part === 'string') return part;
    if (!isObj(part)) return '';
    if (typeof part.text === 'string') return part.text;
    if (typeof part.content === 'string') return part.content;
    return JSON.stringify(part);
  }).filter(Boolean).join('\n');
}

export function unsupportedTranslation(feature) {
  throw new TranslateError(400, 'unsupported_translation', 'Cannot translate ' + feature + ' without losing native behavior');
}

export function pushMessage(messages, role, parts) {
  if (!parts || parts.length === 0) return;
  const prev = messages[messages.length - 1];
  if (prev && prev.role === role) {
    prev.parts.push(...parts);
  } else {
    messages.push({ role, parts: [...parts] });
  }
}

export function estimateAnthropicInputTokens(body) {
  const payload = JSON.stringify({
    system: body?.system ?? null,
    messages: body?.messages ?? [],
    tools: body?.tools ?? [],
  });
  let ascii = 0;
  let nonAscii = 0;
  for (let i = 0; i < payload.length; i += 1) {
    if (payload.charCodeAt(i) < 128) ascii += 1;
    else nonAscii += 1;
  }
  return Math.max(1, Math.ceil(ascii / 4 + nonAscii / 1.5));
}

export function normalizeFinishReason(reason, hasToolCalls) {
  if (hasToolCalls) return 'tool_calls';
  const r = String(reason || '').toLowerCase();
  if (r === 'length' || r === 'max_tokens' || r === 'incomplete') return 'length';
  if (r === 'tool_calls' || r === 'tool_use' || r === 'function_call') return 'tool_calls';
  if (r === 'content_filter' || r === 'safety' || r === 'recitation') return 'content_filter';
  return 'stop';
}
