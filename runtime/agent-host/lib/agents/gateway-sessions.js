import { AsyncLocalStorage } from 'node:async_hooks';
import { randomUUID } from 'node:crypto';

const routed = new Set(['acp:agy', 'acp:gemini', 'acp:kimi', 'acp:qwen', 'acp:zcode']);

export class GatewaySessions {
  #launch = new AsyncLocalStorage();
  #routes = new Map();

  create(backend, channel, endpoint) {
    if (!routed.has(backend)) return;
    const ids = [...new Set([channel.modelSlots?.default, ...channel.models].filter(Boolean)
      .map(id => id.replace(/\[1m\]$/i, '')))];
    if (!ids.length) return;
    const suffix = '-' + randomUUID();
    const slug = endpoint.slug + suffix;
    const rootUrl = endpoint.rootUrl + suffix;
    const route = {
      backend, original: endpoint.slug, channelId: channel.id,
      endpoint: { ...endpoint, slug, rootUrl, v1Url: rootUrl + '/v1' },
      current: ids[0], options: ids.map(id => ({ id, label: id })),
      open: fn => this.#launch.run(route, fn),
      close: () => this.#routes.delete(slug),
    };
    this.#routes.set(slug, route);
    return route;
  }

  endpoint(backend, fallback) {
    const session = this.#launch.getStore();
    return session?.backend === backend ? session.endpoint : fallback;
  }

  resolve(slug, resolveBase) {
    const session = this.#routes.get(slug);
    if (!session) return resolveBase(slug);
    const route = resolveBase(session.original);
    if (!route || route.channel.id !== session.channelId) return null;
    return { ...route, sessionModel: session.current };
  }
}
