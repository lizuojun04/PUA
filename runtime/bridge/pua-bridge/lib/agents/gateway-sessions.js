import { AsyncLocalStorage } from 'node:async_hooks';
import { randomUUID } from 'node:crypto';

// These CLIs have their own model catalogue or accept only a launch-time
// model. Give each process its own gateway path, leaving the agent's native
// model and every other conversation on the same channel untouched.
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
    // Re-check the current binding and credentials on every request. Closing
    // a route or removing a channel must revoke its URLs immediately.
    const route = resolveBase(session.original);
    if (!route || route.channel.id !== session.channelId) return null;
    return { ...route, sessionModel: session.current };
  }
}
