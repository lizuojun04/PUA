import { TranslateError, unsupportedTranslation } from './protocol-shared.js';
import * as openai from './protocol-openai.js';
import * as anthropic from './protocol-anthropic.js';
import * as responses from './protocol-responses.js';
import * as gemini from './protocol-gemini.js';
export { TranslateError, createLruCache, estimateAnthropicInputTokens } from './protocol-shared.js';
export { sanitizeGeminiSchema } from './protocol-gemini.js';

export const protocols = new Map(Object.entries({ openai, anthropic, responses, gemini }));

function codec(id, status = 400) {
  const impl = protocols.get(id);
  if (!impl) throw new TranslateError(status, 'unsupported_protocol', 'Unsupported protocol ' + id);
  return impl;
}

export function decodeRequest(protocol, body, opts = {}) {
  return codec(protocol).decodeRequest(body, opts);
}

export function encodeRequest(protocol, ir, opts = {}) {
  if (['anthropic','gemini'].includes(protocol) && ir.messages.some(m => m.role === 'system' || m.role === 'developer'))
    unsupportedTranslation('developer or interleaved system messages');
  const base = codec(protocol);
  return opts.provider?.encodeRequest ? opts.provider.encodeRequest(ir, opts, base) : base.encodeRequest(ir, opts);
}

export function translateRequest(fromProtocol, toProtocol, body, opts = {}) {
  const ir = decodeRequest(fromProtocol, body, opts);
  const encoded = encodeRequest(toProtocol, ir, opts);
  return { ir, body: encoded };
}


export function translateResponse(fromProtocol, toProtocol, body, opts = {}) {
  const base = codec(fromProtocol, 500);
  const input = opts.provider?.decodeResponse
    ? opts.provider.decodeResponse(body, opts, base) : base.decodeResponse(body, opts);
  return codec(toProtocol, 500).encodeResponse(input, opts);
}

export function createUpstreamStreamDecoder(protocol, opts = {}) {
  const base = codec(protocol, 500);
  return opts.provider?.createUpstreamStreamDecoder
    ? opts.provider.createUpstreamStreamDecoder(opts, base) : base.createUpstreamStreamDecoder(opts);
}

export function createDownstreamStreamEncoder(protocol, opts = {}) {
  return codec(protocol, 500).createDownstreamStreamEncoder(opts);
}

export function createSseParser(onFrame) {
  let buffer = '';
  let eventName = null;
  let dataLines = [];

  const dispatch = () => {
    if (dataLines.length === 0 && eventName === null) return;
    const frame = { event: eventName, data: dataLines.join('\n') };
    eventName = null;
    dataLines = [];
    if (frame.data !== '' || frame.event !== null) onFrame(frame);
  };

  const processLine = rawLine => {
    const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine;
    if (line === '') {
      dispatch();
      return;
    }
    if (line.startsWith(':')) return;
    const colon = line.indexOf(':');
    const field = colon === -1 ? line : line.slice(0, colon);
    let value = colon === -1 ? '' : line.slice(colon + 1);
    if (value.startsWith(' ')) value = value.slice(1);
    if (field === 'event') eventName = value;
    else if (field === 'data') dataLines.push(value);
  };

  return {
    push(chunk) {
      buffer += chunk;
      let idx;
      while ((idx = buffer.indexOf('\n')) !== -1) {
        processLine(buffer.slice(0, idx));
        buffer = buffer.slice(idx + 1);
      }
    },
    flush() {
      if (buffer.length > 0) {
        processLine(buffer);
        buffer = '';
      }
      dispatch();
    },
  };
}


export function createStreamTranslator(fromProtocol, toProtocol, opts = {}) {
  const decoder = createUpstreamStreamDecoder(fromProtocol, opts);
  const encoder = createDownstreamStreamEncoder(toProtocol, opts);
  const redactError = typeof opts.redactError === 'function' ? opts.redactError : null;
  const pendingOut = [];
  let streamError = null;
  let receivedUpstreamEvent = false;

  const emitEvent = ev => {
    const safeEv = ev.type === 'error' && redactError
      ? { ...ev, message: redactError(ev.message), ...(ev.code ? { code: redactError(ev.code) } : {}) }
      : ev;
    if (safeEv.type === 'error') streamError = safeEv;
    pendingOut.push(...encoder.push(safeEv));
  };

  const parser = createSseParser(frame => {
    const events = decoder.push(frame);
    if (events.length > 0) receivedUpstreamEvent = true;
    for (const ev of events) emitEvent(ev);
  });

  return {
    get receivedUpstreamEvent() {
      return receivedUpstreamEvent;
    },
    push(chunk) {
      pendingOut.length = 0;
      streamError = null;
      parser.push(chunk);
      return { frames: [...pendingOut], error: streamError, receivedUpstreamEvent };
    },
    finish() {
      pendingOut.length = 0;
      streamError = null;
      parser.flush();
      if (!receivedUpstreamEvent) {
        return { frames: [], error: streamError, receivedUpstreamEvent: false };
      }
      for (const ev of decoder.finish()) emitEvent(ev);
      pendingOut.push(...encoder.finish());
      return { frames: [...pendingOut], error: streamError, receivedUpstreamEvent: true };
    },
    encodeError(message, code = 'upstream_error') {
      const safeMessage = redactError ? redactError(message) : message;
      const safeCode = redactError ? redactError(code) : code;
      return encoder.push({ type: 'error', message: safeMessage, code: safeCode });
    },
  };
}
