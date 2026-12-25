import * as http from 'node:http';
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { connect } from 'node:net';
import { join } from 'node:path';
import { AgentError } from './errors.js';

const keys = ['http_proxy', 'https_proxy', 'all_proxy', 'no_proxy'];
const names = [...keys, ...keys.map(key => key.toUpperCase()), 'NODE_USE_ENV_PROXY'];
const local = ['localhost', '127.0.0.1', '::1', '[::1]'];
const value = (env, key) => env[key] || env[key.toUpperCase()] || '';
const entries = text => [...new Set(text.split(',').map(s => s.trim()).filter(Boolean))];

export function proxyEnvironment() {
  return Object.fromEntries(names.filter(name => name in process.env).map(name => [name, process.env[name]]));
}

export function routeKey(env) {
  return JSON.stringify(keys.map(key => {
    const raw = value(env, key);
    if (key === 'no_proxy') return entries(raw).filter(s => !local.includes(s)).sort();
    return URL.canParse(raw) ? new URL(raw).href : raw;
  }));
}

function address(raw, protocols) {
  const url = typeof raw === 'string' && URL.canParse(raw) && new URL(raw);
  if (!url || !protocols.includes(url.protocol) || !url.hostname || url.username || url.password ||
      (url.pathname && url.pathname !== '/') || url.search || url.hash)
    throw new AgentError('bad-request', 'Enter a proxy URL with scheme and host, without credentials or paths.');
  return url.protocol + '//' + url.host;
}

export function networkSettings(input) {
  const { mode, httpProxy, httpsProxy, socksProxy, noProxy = '' } = input ?? {};
  if (mode === 'direct' || mode === 'auto') return { mode };
  if (mode !== 'manual' || typeof noProxy !== 'string' || /[\0\r\n]/.test(noProxy))
    throw new AgentError('bad-request', 'Invalid Host network settings.');
  const proxy = address(httpProxy, ['http:', 'https:']);
  return {
    mode, httpProxy: proxy, httpsProxy: httpsProxy ? address(httpsProxy, ['http:', 'https:']) : proxy,
    socksProxy: socksProxy ? address(socksProxy, ['socks5:', 'socks5h:']) : '',
    noProxy: entries(noProxy).join(','),
  };
}

export function routedEnv(settings, source) {
  const auto = settings.mode === 'auto';
  const all = auto ? value(source, 'all_proxy') : settings.socksProxy;
  const fallback = /^https?:\/\//i.test(all) ? all : '';
  const httpProxy = auto ? value(source, 'http_proxy') || fallback : settings.httpProxy;
  const httpsProxy = auto ? value(source, 'https_proxy') || httpProxy : settings.httpsProxy;
  const skip = auto ? value(source, 'no_proxy') : settings.noProxy;
  const bypass = entries([...(skip ? [skip] : []), ...local].join(',')).join(',');
  const env = {};
  const values = [httpProxy, httpsProxy, all, bypass];
  keys.forEach((key, index) => {
    if (values[index]) env[key] = env[key.toUpperCase()] = values[index];
  });
  if (httpProxy || httpsProxy) env.NODE_USE_ENV_PROXY = '1';
  return env;
}

function replace(env, next) {
  for (const name of names) delete env[name];
  Object.assign(env, next);
}

function probe(raw) {
  return new Promise(resolve => {
    const url = new URL(raw);
    const socket = connect({ host: url.hostname.replace(/^\[|\]$/g, ''), port: Number(url.port || (url.protocol === 'https:' ? 443 : 80)) });
    function finish(error) {
      socket.destroy();
      resolve(error);
    }
    socket.setTimeout(1200, () => finish('ETIMEDOUT'));
    socket.once('connect', () => finish());
    socket.once('error', e => finish(e.code));
  });
}

async function check([name, url]) {
  const start = Date.now();
  try {
    const res = await fetch(url, { method: 'HEAD', redirect: 'manual', signal: AbortSignal.timeout(8000) });
    return { name, result: 'HTTP ' + res.status, ms: Date.now() - start };
  } catch (err) {
    const cause = err.cause;
    const code = cause?.code ?? cause?.errors?.[0]?.code;
    const result = err.name === 'TimeoutError' ? 'Timeout' : code ?? 'Connection failed';
    return { name, result, ms: Date.now() - start };
  }
}

export class HostNetwork {
  #original = proxyEnvironment();
  #restore;
  #timer;
  #error;
  #env;
  #revision = 0;
  constructor(root, cli, changed) {
    this.root = root;
    this.file = join(root, 'network.json');
    this.cli = cli;
    this.changed = changed;
  }

  async start() {
    let settings;
    try { settings = JSON.parse(await readFile(this.file, 'utf8')); }
    catch (e) {
      if (e.code !== 'ENOENT') throw e;
      settings = { mode: 'auto' };
    }
    try { await this.apply(settings, false); }
    catch (e) {
      if (e.code !== 'unsupported-proxy') throw e;
      this.settings = settings;
      this.#error = e.message;
      this.refresh = async () => {};
      this.changed();
    }
  }

  async apply(input, save = true) {
    const settings = networkSettings(input);
    const source = { ...process.env };
    replace(source, this.#original);
    const auto = settings.mode === 'auto' ? (await this.cli.resolve({ baseEnv: source, refresh: true, raw: true })).env : {};
    const env = routedEnv(settings, auto);
    const urls = [...new Set([env.http_proxy, env.https_proxy].filter(Boolean))];
    if (urls.some(raw => !URL.canParse(raw) || !/^https?:\/\//i.test(raw)) || (!urls.length && env.all_proxy))
      throw new AgentError('unsupported-proxy', 'Host requests need an HTTP or HTTPS proxy. Set a mixed HTTP port.');
    if (urls.length && !http.setGlobalProxyFromEnv)
      throw new AgentError('unsupported-proxy', 'This Node runtime lacks HTTP proxy support.');
    if (save) {
      await mkdir(this.root, { recursive: true, mode: 0o700 });
      await writeFile(this.file + '.tmp', JSON.stringify(settings), { mode: 0o600 });
      await rename(this.file + '.tmp', this.file);
    }
    this.#restore?.();
    replace(process.env, env);
    this.#restore = http.setGlobalProxyFromEnv?.(env);
    this.cli.networkEnv = this.#env = env;
    this.cli.invalidate();
    this.settings = settings;
    const revision = ++this.#revision;
    clearTimeout(this.#timer);
    let pending;
    const refresh = async () => {
      clearTimeout(this.#timer);
      const errors = await Promise.all(urls.map(probe));
      if (revision !== this.#revision) return;
      const error = errors.find(Boolean);
      if (error !== this.#error) {
        this.#error = error;
        this.changed();
      }
      if (urls.length) this.#timer = setTimeout(this.refresh, error ? 2000 : 30000).unref();
    };
    this.refresh = () => pending ??= refresh().finally(() => { pending = undefined; });
    await this.refresh();
    this.changed();
  }

  get status() {
    return { mode: this.settings.mode, revision: this.#revision, proxy: !!this.#env?.https_proxy, error: this.#error };
  }

  async ready() {
    if (this.#error) await this.refresh();
    if (this.#error) throw new AgentError('proxy-unavailable', 'Host proxy unavailable (' + this.#error + '). Check Host network settings.');
  }

  async read(test) {
    let checks;
    if (test) {
      await this.refresh();
      if (this.#error) return { settings: this.settings, status: this.status, checks: [{ name: 'Proxy', result: this.#error, ms: 0 }] };
      checks = await Promise.all([
        ['Codex', 'https://chatgpt.com/'], ['Antigravity', 'https://cloudcode-pa.googleapis.com/'],
        ['Claude', 'https://api.anthropic.com/'], ['Gemini', 'https://generativelanguage.googleapis.com/'],
        ['DSH', 'https://api.deepseek.com/'], ['Kimi', 'https://api.moonshot.ai/'],
        ['npm', 'https://registry.npmjs.org/'], ['GitHub', 'https://github.com/'],
      ].map(check));
    }
    return { settings: this.settings, status: this.status, checks };
  }

  dispose() {
    this.#revision++;
    clearTimeout(this.#timer);
    if (!this.#env) return;
    this.#restore?.();
    replace(process.env, this.#original);
    delete this.cli.networkEnv;
    this.cli.invalidate();
  }
}
