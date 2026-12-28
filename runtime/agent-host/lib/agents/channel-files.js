import { createHash, randomUUID } from 'node:crypto';
import { mkdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { AgentError } from './errors.js';

export const storeFailed = () => new AgentError('api-key-store-failed', 'the API key could not be read or saved on this host');

export function writeJson(file, data) {
  const temporary = `${file}.${randomUUID()}.tmp`;
  try {
    mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
    writeFileSync(temporary, `${JSON.stringify(data, null, 2)}\n`, { mode: 0o600, flag: 'wx' });
    renameSync(temporary, file);
  } catch {
    try { rmSync(temporary, { force: true }); } catch {}
    throw storeFailed();
  }
}

export const GOOGLE_GEMINI_DEFAULT = 'https://generativelanguage.googleapis.com/v1beta';
export const OPENAI_DEFAULT = 'https://api.openai.com/v1';
export const ANTHROPIC_DEFAULT = 'https://api.anthropic.com';
export const MODEL_APIS = { openai: 'openai-completions', anthropic: 'anthropic-messages', responses: 'openai-responses', gemini: 'google-generative-ai' };
export function primaryModelOf(channel) {
  return channel.modelSlots?.default || channel.models?.[0];
}

export function credentialScopeOf(dataRoot) {
  return createHash('sha256').update(resolve(dataRoot)).digest('hex').slice(0, 8);
}
