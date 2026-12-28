import { stripVTControlCharacters } from 'node:util';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { updateStandalone } from '../../codex-standalone.js';
import { cleanAgentDiagnostic } from '../../diagnostics.js';

const DEVICE_URL = 'https://auth.openai.com/codex/device';
function deviceChallenge(output) {
  const text = stripVTControlCharacters(output);
  const url = /Open this link in your browser[^\n]*\n[ \t]+(\S+)[ \t]*\r?\n/.exec(text)?.[1];
  const code = /Enter this one-time code[^\n]*\n[ \t]+(\S+)[ \t]*\r?\n/.exec(text)?.[1];
  if (url === undefined || code === undefined) return undefined;
  return url === DEVICE_URL && /^[A-Za-z0-9-]{1,128}$/.test(code) ? { url, code } : null;
}

export const login = {
  view: { backend: 'codex', method: 'device-code', command: 'codex login --device-auth', login: true },
  executable: ['codex', 'Codex'], status: ['login', 'status'], checkBeforeLogin: true,
  signedIn: env => ['OPENAI_API_KEY', 'CODEX_API_KEY'].some(name => env[name]?.trim()),
  missing: output => stripVTControlCharacters(output).trim() === 'Not logged in',
  args: ['login','--device-auth'], stdin: 'ignore', challenge: deviceChallenge,
};
export const canRecreate = error => /no rollout found/i.test(error.message);

export const distribution = {
  target({row,base,sameFile,file,env}) {
    if (!row.overridePath && sameFile(file, join(env.CODEX_HOME || join(homedir(), '.codex'), 'packages/standalone/current/bin/codex')))
      return { ...base, standalone: true, packages: ['@openai/codex'] };
  },
  async standalone({spec,update,signal,onProgress,verify}) {
    const manager = 'codex';
    onProgress?.({ stage: 'starting', manager, text: 'Updating standalone Codex' });
    try { await updateStandalone(update, signal, onProgress); }
    catch (error) { return { ok: false, tail: [cleanAgentDiagnostic(error.message)] }; }
    const detected = await verify();
    return detected.installed && detected.version === spec.version ? { ok: true }
      : { ok: false, tail: ['Codex did not switch to ' + spec.version] };
  },
};

const VALID_ENV_KEY = /^[A-Za-z_][A-Za-z0-9_]*$/u;

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const CODEX_CREDENTIAL_ENV = /(?:API[_-]?KEY|TOKEN|SECRET|PASSWORD|AUTHORIZATION)/iu;
function codexEnvOf(extraEnv) {
  if (!isObject(extraEnv)) return undefined;
  const env = {};
  for (const [k, v] of Object.entries(extraEnv)) {
    if (VALID_ENV_KEY.test(k) && !CODEX_CREDENTIAL_ENV.test(k) && typeof v === 'string' && v.trim()) env[k] = v.trim();
  }
  return Object.keys(env).length > 0 ? env : undefined;
}

function codexModelsOf({ model, models, modelSlots }) {
  const ordered = [];
  const primary = modelSlots?.default || model;
  if (primary) ordered.push(primary);
  for (const each of models ?? []) if (each && !ordered.includes(each)) ordered.push(each);
  return ordered.length > 0 ? Object.fromEntries(ordered.map(each => [each, each])) : undefined;
}

export const keys = {
  stores: (module, dir, debug) => ({
    channels: module.fileCodexChannels(dir, debug), prefs: module.fileCodexPrefs(dir, debug),
  }),
  model: channel => Object.keys(channel.models ?? {})[0],
  preference: model => model,
  serialize({ id, name, tokenRef, url, model, models, modelSlots, headers, extraEnv, gateway }) {
    const codexModels = codexModelsOf({ model, models, modelSlots });
    const env = codexEnvOf(extraEnv);
    return { id, name, baseUrl: url, tokenRef, ...(codexModels ? { models: codexModels } : {}), ...(env ? { env } : {}) };
  },
};

export { native } from './native.js';
