import { credentialsDir } from './pua-home.js';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { AgentError } from './errors.js';

import { bundledPlugins } from './harness-plugins.js';
import { channelAdapter } from './channel-adapters.js';
import { credentialScopeOf, storeFailed, writeJson } from './channel-files.js';
export { credentialScopeOf, storeFailed, writeJson };
const driver = backend => bundledPlugins.get(backend)?.services.keys;
export const providerStore = backend => bundledPlugins.get(backend)?.services.providerStore;
export const API_KEY_BACKENDS = new Set([...bundledPlugins.keys()].filter(driver));

const text = (value, max) => (typeof value === 'string' && value.trim() && value.length <= max ? value.trim() : undefined);
export function prepareChannelCredentials(dataRoot) {
  const home = credentialsDir(dataRoot);
  mkdirSync(home, { recursive: true, mode: 0o700 });
  try { writeFileSync(join(home, '.credentials.yaml'), 'version: 1\n', { flag: 'wx', mode: 0o600 }); }
  catch (error) { if (error.code !== 'EEXIST') throw storeFailed(); }
}

function storesOf(module, backend, dir, debug, scope) {
  if (!API_KEY_BACKENDS.has(backend)) throw new AgentError('unsupported', `${backend} takes no API key here`);
  const derivedScope = scope ?? credentialScopeOf(dirname(dirname(dir)));
  return {
    backend, dir,
    ...driver(backend).stores(module, dir, debug),
    tokens: module.fileChannelTokens(credentialsDir(dirname(dirname(dir))), debug),
    ref: id => module.channelTokenRef(`pua-${derivedScope}-${backend}-${id}`),
  };
}

const modelOf = (backend, channel) => driver(backend).model?.(channel);

function rowsOf(stores) {
  const data = stores.channels.read();
  return {
    active: data.active ?? null,
    keys: data.channels.map(channel => {
      const model = modelOf(stores.backend, channel);
      return {
        id: channel.id, name: channel.name,
        ...(channel.baseUrl === undefined ? {} : { baseUrl: channel.baseUrl }),
        ...(model === undefined ? {} : { model }),
        key: channel.tokenRef === undefined ? undefined : stores.tokens.read(channel.tokenRef),
      };
    }),
  };
}

const tailed = ({ key, ...row }) => ({ ...row, ...(key === undefined ? {} : { keyTail: key.slice(-4) }) });

function view(stores) {
  const { active, keys } = rowsOf(stores);
  return { backend: stores.backend, active, keys: keys.map(tailed) };
}

function resetModel(stores, model) {
  stores.prefs?.write({ model: driver(stores.backend).preference?.(model) ?? null });
}

function activate(stores, id) {
  stores.channels.setActive(id);
  const data = stores.channels.read();
  if (data.active !== id) throw storeFailed();
  resetModel(stores, modelOf(stores.backend, data.channels.find(channel => channel.id === id)));
}

function deactivate(stores) {
  if (stores.clear) {
    stores.channels.setActive(null);
    stores.clear();
    return;
  }
  const file = join(stores.dir, 'channels.json');
  let data;
  try {
    data = JSON.parse(readFileSync(file, 'utf8'));
  } catch (error) {
    if (error.code === 'ENOENT') return;
    throw storeFailed();
  }
  if (data?.active === undefined) return;
  delete data.active;
  writeJson(file, data);
  resetModel(stores);
}

export function deactivateApiKey(module, backend, dir, debug) {
  deactivate(storesOf(module, backend, dir, debug));
}

export function activeApiKey(dir, backend) {
  const storage = driver(backend);
  let data;
  try {
    data = JSON.parse(readFileSync(join(dir, storage?.file ?? 'channels.json'), 'utf8'));
  } catch {
    return undefined;
  }
  const rows = data?.[storage?.rows ?? 'channels'];
  const channel = typeof data?.active === 'string' && Array.isArray(rows)
    ? rows.find(row => row?.id === data.active) : undefined;
  return channel === undefined ? undefined : { id: channel.id, name: channel.name || channel.id };
}

export function apiKeyEnv(module, backend, dir, debug) {
  const stores = storesOf(module, backend, dir, debug);
  const data = stores.channels.read();
  if (data.active === null) return {};
  const channel = data.channels.find(row => row.id === data.active);
  const key = channel && stores.tokens.read(channel.tokenRef);
  if (!key) throw storeFailed();
  return { [driver(backend).variable]: key };
}

export function listApiKeys(module, backend, dir, debug) {
  if (providerStore(backend)) return providerStore(backend).view();
  return view(storesOf(module, backend, dir, debug));
}

export function checkedKey(key) {
  if (!/^[\x21-\x7e]+$/.test(key)) throw new AgentError('api-key-invalid', 'an API key is printable ASCII without spaces');
  return key;
}

function isPrivateLanHost(hostname) {
  const host = hostname.toLowerCase();
  if (host === 'localhost' || host === '127.0.0.1' || host === '::1' || host === '[::1]' || host.endsWith('.local')) return true;
  if (/^10\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host) || /^192\.168\.\d{1,3}\.\d{1,3}$/.test(host)) return true;
  return /^172\.(?:1[6-9]|2\d|3[0-1])\.\d{1,3}\.\d{1,3}$/.test(host);
}

function validateEndpoint(value) {
  const fail = () => {
    throw new Error();
  };
  const input = value.trim();
  if (input === "" || /[\s\\]/u.test(input) || input.includes("?") || input.includes("#")) return fail();
  let url;
  try {
    url = new URL(input);
  } catch {
    return fail();
  }
  if (url.protocol !== "https:" && !(url.protocol === "http:" && (url.hostname === "localhost" || url.hostname === "127.0.0.1")) || url.username !== "" || url.password !== "") return fail();
  for (const encoded of url.pathname.split("/")) {
    let segment;
    try {
      segment = decodeURIComponent(encoded);
    } catch {
      return fail();
    }
    if (/^(?:sk-|(?:api[_-]?key|key|token|secret)=)/iu.test(segment) || /^[A-Za-z0-9_]{24,}$/u.test(segment) || /^[A-Za-z0-9_-]{24,}$/u.test(segment) && /[0-9A-Z_]/u.test(segment) || /^[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}$/u.test(segment)) return fail();
  }
  return url.href;
}

export function checkedUrl(_module, url, { allowLanHttp = false } = {}) {
  try {
    return validateEndpoint(url);
  } catch {
    if (allowLanHttp && typeof url === 'string') {
      const input = url.trim();
      if (input && !/[\s\\]/u.test(input) && !input.includes('?') && !input.includes('#')) {
        try {
          const parsed = new URL(input);
          if (parsed.protocol === 'http:' && !parsed.username && !parsed.password && isPrivateLanHost(parsed.hostname)) {
            const hostPart = parsed.hostname.includes(':') && !parsed.hostname.startsWith('[') ? `[${parsed.hostname}]` : parsed.hostname;
            const portPart = parsed.port ? `:${parsed.port}` : '';
            validateEndpoint(`https://${hostPart}${portPart}${parsed.pathname}`);
            return parsed.href;
          }
        } catch {  }
      }
    }
    throw new AgentError('api-key-url-invalid', 'the base URL must be https (http only for localhost), without credentials, query or fragment');
  }
}

function keyFields(module, raw, withUrl) {
  const name = text(raw?.name, 128);
  const key = text(raw?.key, 8192);
  const baseUrl = text(raw?.baseUrl, 2048);
  if (!name || !key || (withUrl && !baseUrl)) throw new AgentError('bad-request', withUrl
    ? 'an API key needs a name, a base URL and the key' : 'an API key needs a name and the key');
  checkedKey(key);
  return withUrl ? { name, key, url: checkedUrl(module, baseUrl) } : { name, key };
}

export function apiKeyRows(module, backend, dir, debug, { scope } = {}) {
  return providerStore(backend) ? { active: null, keys: providerStore(backend).rows() } : rowsOf(storesOf(module, backend, dir, debug, scope));
}

export function saveApiKey(module, backend, dir, raw, debug) {
  if (providerStore(backend)) return providerStore(backend).save(module, raw, keyFields);
  const { name, key, url } = keyFields(module, raw, !channelAdapter(backend)?.implicitEndpoint);
  return putApiKey(module, backend, dir, { id: module.channelProfileSlug(name), name, key, url, model: text(raw?.model, 256) }, debug);
}

export function putApiKey(module, backend, dir, { id, name, key, url, model, models, modelSlots, headers, extraEnv, gateway = false }, debug, { scope } = {}) {
  if (typeof key !== 'string' || !key) throw new AgentError('missing-key', 'the channel API key is missing on this host');
  const stores = storesOf(module, backend, dir, debug, scope);
  const tokenRef = stores.ref(id);
  prepareChannelCredentials(dirname(dirname(dir)));
  stores.tokens.write(tokenRef, key);
  if (stores.tokens.read(tokenRef) !== key) throw storeFailed();
  const row = driver(backend).serialize({ id, name, tokenRef, url, model, models, modelSlots, headers, extraEnv, gateway });
  stores.channels.save(row);
  activate(stores, id);
  return view(stores);
}

export function useApiKey(module, backend, dir, id, debug) {
  const stores = storesOf(module, backend, dir, debug);
  if (id === null) deactivate(stores);
  else if (stores.channels.read().channels.some(channel => channel.id === id)) activate(stores, id);
  else throw new AgentError('unknown-api-key', 'no such API key on this host');
  return view(stores);
}

export function removeApiKey(module, backend, dir, id, debug, { scope } = {}) {
  if (providerStore(backend)) return providerStore(backend).remove(id);
  const stores = storesOf(module, backend, dir, debug, scope);
  const before = stores.channels.read();
  const channel = before.channels.find(row => row.id === id);
  if (channel === undefined) throw new AgentError('unknown-api-key', 'no such API key on this host');
  stores.channels.remove(id);
  if (stores.channels.read().channels.some(row => row.id === id)) throw storeFailed();
  if (channel.tokenRef === stores.ref(id)) {
    stores.tokens.erase(channel.tokenRef);
  }
  if (before.active === id) {
    if (stores.clear) stores.clear();
    else resetModel(stores);
  }
  return view(stores);
}
