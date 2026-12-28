import { AgentError } from './errors.js';

const fail = () => new AgentError('plugin-failed', 'A Host plugin failed. Check plugin status on the host.');
const normalize = url => url.replace(/\/+$/, '');
const keyOf = (protocol, url) => protocol + ' ' + normalize(url);

// A scope belongs to one Host, never to the process or to a connected client.
class Scope {
  controller = new AbortController();
  get signal() { return this.controller.signal; }
  constructor(id, dir, report) {
    this.id = id;
    this.warn = reason => report(dir, reason);
  }
  protect(target, sync = false) {
    const methods = new Map();
    return new Proxy(Object.create(null), {
      ownKeys: () => Reflect.ownKeys(target),
      getOwnPropertyDescriptor: (_, k) => Object.hasOwn(target, k) ? { enumerable: true, configurable: true } : undefined,
      has: (_, k) => k in target,
      set: (_, k, v) => Reflect.set(target, k, v),
      get: (_, k) => {
        const fn = target[k];
        if (typeof fn !== 'function') return fn;
        if (!methods.has(k)) methods.set(k, (...args) => {
          const failed = () => {
            this.warn('plugin hook failed: ' + String(k));
            if (['dispose', 'disposeModule', 'focus'].includes(k)) return;
            if (k === 'commands' || k === 'mcpCatalog') return [];
            if (k === 'detect') return { installed: false };
            throw fail();
          };
          try {
            const value = fn.apply(target, args);
            if (value?.then) {
              if (!sync && k !== 'commands') return Promise.resolve(value).catch(failed);
              Promise.resolve(value).catch(() => {});
              throw Error();
            }
            if (k === 'commands') {
              if (!Array.isArray(value) || value.some(c => typeof c?.name !== 'string' ||
                  (c.aliases && (!Array.isArray(c.aliases) || c.aliases.some(a => typeof a !== 'string'))))) throw Error();
              return value.map(command => this.protect(command));
            }
            if (k === 'createUpstreamStreamDecoder') return this.protect(value, true);
            return value;
          } catch { return failed(); }
        });
        return methods.get(k);
      },
    });
  }
  async close() {
    this.controller.abort();
    for (const stop of [this.cleanup, this.deactivate]) {
      try { await stop?.(); } catch { this.warn('plugin shutdown failed'); }
    }
  }
}

export class HostExtensions {
  active = new Map();
  providers = new Map();
  panels = new Map();

  scope(id, dir, report) { return new Scope(id, dir, report); }

  prepare({ provider, panels = [] }, hooks) {
    let endpoint;
    if (provider) {
      const { protocol, baseUrl } = provider;
      if (!['openai','responses','gemini','anthropic'].includes(protocol) || !/^https?:\/\//.test(baseUrl) ||
          !URL.canParse(baseUrl) || !hooks.provider) throw Error();
      endpoint = keyOf(protocol, baseUrl);
      if (this.providers.has(endpoint)) throw Error();
      for (const method of ['encodeRequest','decodeResponse','createUpstreamStreamDecoder','headers','modelsUrl',
        'inferenceUrl','modelIds','countTokensUrl']) {
        if (method in hooks.provider && typeof hooks.provider[method] !== 'function') throw Error();
      }
    }
    if (!Array.isArray(panels)) throw Error();
    const commands = new Map();
    for (const { name, description, argumentHint } of panels) {
      if (!/^[a-z][a-z0-9_-]*$/.test(name) || typeof name !== 'string' || this.panels.has(name) || commands.has(name) ||
          typeof hooks.panels?.[name]?.open !== 'function' || typeof hooks.panels[name].action !== 'function') throw Error();
      commands.set(name, { name, description, argumentHint });
    }
    return scope => {
      if (endpoint) this.providers.set(endpoint, scope.protect(hooks.provider, true));
      for (const [name, info] of commands) this.panels.set(name, { ...info, panel: scope.protect(hooks.panels[name]) });
      this.active.set(scope.id, scope);
    };
  }

  provider(protocol, url) { return url ? this.providers.get(keyOf(protocol, url)) : undefined; }
  abort() { for (const p of this.active.values()) p.controller.abort(); }
  async close() {
    for (const p of [...this.active.values()].reverse()) await p.close();
    this.active.clear();
    this.providers.clear();
    this.panels.clear();
  }
}
