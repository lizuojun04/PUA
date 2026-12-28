import { credentialsDir } from '../../pua-home.js';
import { readFileSync, rmSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { AgentError } from '../../errors.js';
import { storeFailed, writeJson, credentialScopeOf, MODEL_APIS as protocols } from '../../channel-files.js';

export const PI_APIS = new Set(['openai-completions', 'openai-responses', 'anthropic-messages', 'google-generative-ai']);
const PI_OWNED = 'pua-';

const text = (value, max) => (typeof value === 'string' && value.trim() && value.length <= max ? value.trim() : undefined);
const tailed = ({ key, ...row }) => ({ ...row, ...(key === undefined ? {} : { keyTail: key.slice(-4) }) });

export function piFile(name) {
  const dir = process.env.PI_CODING_AGENT_DIR;
  const agentDir = dir === '~' ? homedir() : dir?.startsWith('~/') ? join(homedir(), dir.slice(2)) : dir;
  return join(agentDir || join(homedir(), '.pi', 'agent'), name);
}
const piModelsFile = () => piFile('models.json');

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);

export function readPiJson(file) {
  let source;
  try {
    source = readFileSync(file, 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT') return {};
    throw storeFailed();
  }
  const json = source.replace(/^\uFEFF/, '')
    .replace(/"(?:\\.|[^"\\])*"|\/\/[^\n]*/g, match => (match[0] === '"' ? match : ''))
    .replace(/"(?:\\.|[^"\\])*"|,(\s*[}\]])/g, (match, tail) => tail ?? match);
  let data;
  try { data = JSON.parse(json); } catch {  }
  if (!isObject(data) || !(data.providers === undefined || isObject(data.providers))) {
    throw new AgentError('api-key-store-failed', `pi's ${basename(file)} is not valid; fix it on this host first`);
  }
  return data;
}

export const piKey = key => key.replace(/[$!]/g, '$$$&');

export const piHasOAuth = (auth, provider) => {
  const entry = auth?.[provider];
  return entry === 'oauth' || (isObject(entry) && entry.type === 'oauth');
};

export function piOAuthBackupRef(dir, provider, scope) {
  const sanitized = String(provider ?? '').toUpperCase().replace(/[^A-Z0-9]+/g, '_').replace(/^_+|_+$/g, '') || 'PROVIDER';
  const derivedScope = (scope ?? credentialScopeOf(dirname(dirname(dir)))).toUpperCase();
  return `CHANNEL_PUA_${derivedScope}_PI_OAUTH_BACKUP_${sanitized}_TOKEN`;
}

export function backupPiOAuth(dir, provider, entry, { tokens, module, debug, scope } = {}) {
  const tokenStore = tokens ?? module?.fileChannelTokens?.(credentialsDir(dirname(dirname(dir))), debug);
  if (!tokenStore) throw storeFailed();
  const ref = piOAuthBackupRef(dir, provider, scope);
  if (tokenStore.read(ref) !== undefined) return;
  const serialized = JSON.stringify(entry);
  tokenStore.write(ref, serialized);
  if (tokenStore.read(ref) !== serialized) throw storeFailed();
}

export function restorePiOAuth(dir, provider, { tokens, module, debug, scope } = {}) {
  const tokenStore = tokens ?? module?.fileChannelTokens?.(credentialsDir(dirname(dirname(dir))), debug);
  const ref = piOAuthBackupRef(dir, provider, scope);
  const raw = tokenStore?.read(ref);
  if (raw === undefined) return false;
  let saved;
  try { saved = JSON.parse(raw); }
  catch { throw storeFailed(); }
  const authFile = piFile('auth.json');
  const auth = readPiJson(authFile);
  auth[provider] = saved;
  writeJson(authFile, auth);
  tokenStore.erase(ref);
  return true;
}

function piRows() {
  const providers = readPiJson(piModelsFile()).providers ?? {};
  return Object.entries(providers).filter(([id, row]) => id.startsWith(PI_OWNED) && isObject(row)).map(([id, row]) => ({
    id: id.slice(PI_OWNED.length), name: row.name ?? id, baseUrl: row.baseUrl, api: row.api,
    models: (Array.isArray(row.models) ? row.models : []).map(model => model?.id),
    key: String(row.apiKey ?? '').replace(/\$([$!])/g, '$1'),
  }));
}

function piView() {
  return { backend: 'acp:pi', active: null, keys: piRows().map(({ models, ...row }) => tailed({ ...row, model: models.join(', ') })) };
}

export function putPiEndpoint({ id, name, key, url, api, models }) {
  if (typeof key !== 'string' || !key) throw new AgentError('missing-key', 'the channel API key is missing on this host');
  const file = piModelsFile();
  const data = readPiJson(file);
  data.providers = { ...data.providers, [PI_OWNED + id]: {
    name, baseUrl: url.replace(/\/$/, ''), api, apiKey: piKey(key), models: models.map(model => ({ id: model })),
  } };
  writeJson(file, data);
  return piView();
}

function savePiEndpoint(module, raw, keyFields) {
  const { name, key, url } = keyFields(module, raw, true);
  const models = text(raw?.model, 4096)?.split(',').map(model => model.trim()).filter(Boolean);
  if (!models?.length) throw new AgentError('bad-request', 'a pi endpoint needs at least one model id');
  const api = raw?.api ?? 'openai-completions';
  if (!PI_APIS.has(api)) throw new AgentError('bad-request', `api must be one of ${[...PI_APIS].join(', ')}`);
  return putPiEndpoint({ id: module.channelProfileSlug(name), name, key, url, api, models });
}

function removePiEndpoint(id) {
  const file = piModelsFile();
  const data = readPiJson(file);
  if (!Object.hasOwn(data.providers ?? {}, PI_OWNED + id)) throw new AgentError('unknown-api-key', 'no such API key on this host');
  delete data.providers[PI_OWNED + id];
  if (Object.keys(data.providers).length === 0) delete data.providers;
  if (Object.keys(data).length === 0) {
    try { rmSync(file); } catch { throw storeFailed(); }
  } else writeJson(file, data);
  return piView();
}

function piRoute(channel, offers, auth) {
  const hasModels = channel.models.length > 0 || Boolean(channel.modelSlots?.default);
  const hasEndpoint = Object.keys(channel.endpoints).length > 0 && hasModels;
  if (channel.transport === 'gateway') return hasEndpoint ? 'endpoint' : undefined;
  if (channel.modelProvider !== undefined && offers?.has(channel.modelProvider) !== false) {
    if (auth && piHasOAuth(auth, channel.modelProvider) && hasEndpoint) return 'endpoint';
    return 'provider';
  }
  return hasEndpoint ? 'endpoint' : undefined;
}

const piSignedIn = (channel, key, auth) => channel.modelProvider !== undefined && Boolean(key)
  && auth[channel.modelProvider]?.type === 'api_key' && auth[channel.modelProvider].key === piKey(key);

export const providerStore = {
  view: piView, rows: piRows, remove: removePiEndpoint, save: savePiEndpoint,
  route: piRoute, signedIn: piSignedIn,
  auth: () => readPiJson(piFile('auth.json')),
  offers: login => login?.piKeyProviders(),
  protocol: row => Object.keys(protocols).find(id => protocols[id] === row.api),
  owned() {
    try { return new Set(piRows().map(row => row.id)); } catch { return new Set(); }
  },
  async apply({ backend, channel, id, key, offers, auth, login, dir, gw, tokens, scope, defaults }) {
    const isGateway = Boolean(gw);
    const route = piRoute(channel, offers, auth);
    if (route === 'endpoint') {
      const protocol = Object.keys(protocols).find(each => channel.endpoints[each] !== undefined) ?? 'openai';
      const modelsList = channel.models.length > 0 ? channel.models : (channel.modelSlots?.default ? [channel.modelSlots.default] : []);
      const url = isGateway
        ? (protocol === 'anthropic' ? gw.rootUrl : protocol === 'gemini' ? `${gw.rootUrl}/v1beta` : gw.v1Url)
        : (channel.endpoints[protocol] || defaults[protocol]);
      putPiEndpoint({
        id: id,
        name: channel.name,
        key: isGateway ? gw.token : key,
        url,
        api: protocols[protocol],
        models: modelsList,
      });
    } else {
      const hadOAuth = piHasOAuth(auth, channel.modelProvider);
      const backupOpts = { tokens: tokens, scope: scope };
      if (hadOAuth) backupPiOAuth(dir, channel.modelProvider, auth[channel.modelProvider], backupOpts);
      const ok = await login.providers(backend).piApiKey(channel.modelProvider, piKey(key));
      if (!ok) {
        if (hadOAuth) restorePiOAuth(dir, channel.modelProvider, backupOpts);
        throw new AgentError('channel-unfit', `pi's ${channel.modelProvider} sign-in asks for more than a key`);
      }
    }
  },
  async deactivate({ backend, channel, key, auth, login, dir, tokens, scope }) {
    if (!piSignedIn(channel, key, auth)) return;
    await login.auth(backend, 'logout', undefined, false, undefined, channel.modelProvider);
    restorePiOAuth(dir, channel.modelProvider, { tokens, scope });
  },
};
