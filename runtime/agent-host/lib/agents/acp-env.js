import { bundledPlugins, customChannel } from './harness-plugins.js';
import { createHash } from 'node:crypto';
import { rmSync } from 'node:fs';
import { join } from 'node:path';

import { OPENAI_DEFAULT, ANTHROPIC_DEFAULT, primaryModelOf } from './channel-files.js';

const BUILTIN_SLUGS = Object.fromEntries([...bundledPlugins].map(([id, plugin]) => [id, plugin.slug]));

export function channelHomeSlug(backendId) {
  return BUILTIN_SLUGS[backendId] ?? `c-${createHash('sha256').update(String(backendId)).digest('hex').slice(0, 8)}`;
}

export function createDynamicEnv(resolver, baseEnv = undefined) {
  const snapshot = () => {
    const resolved = resolver() ?? {};
    return baseEnv ? { ...baseEnv, ...resolved } : resolved;
  };
  return new Proxy({}, {
    ownKeys() {
      return Reflect.ownKeys(snapshot());
    },
    getOwnPropertyDescriptor(_target, prop) {
      const current = snapshot();
      if (!Object.hasOwn(current, prop)) return undefined;
      return { configurable: true, enumerable: true, writable: true, value: current[prop] };
    },
    get(_target, prop) {
      return snapshot()[prop];
    },
    has(_target, prop) {
      return Object.hasOwn(snapshot(), prop);
    },
  });
}

export function attachCustomAcpEnv(spec, resolver) {
  const wrapped = { ...spec };
  const proxy = createDynamicEnv(resolver);
  Object.defineProperty(wrapped, 'env', {
    enumerable: false,
    configurable: true,
    get() { return proxy; },
  });
  return wrapped;
}

export function attachPresetAcpChannel(spec, { resolveEnv, resolveArgs } = {}) {
  const wrapped = { ...spec };
  if (resolveEnv) {
    wrapped.env = createDynamicEnv(resolveEnv, spec.env);
  }
  if (resolveArgs) {
    const baseArgs = [...(spec.args ?? [])];
    Object.defineProperty(wrapped, 'args', {
      enumerable: true,
      configurable: true,
      get() { return resolveArgs(baseArgs); },
    });
  }
  return wrapped;
}

export function channelHomeDir(dataRoot, backendId) {
  return join(dataRoot, 'channel-homes', channelHomeSlug(backendId));
}

export function cleanChannelHome(dataRoot, backendId) {
  try {
    rmSync(channelHomeDir(dataRoot, backendId), { recursive: true, force: true });
  } catch {  }
}

export function syncAcpChannelFiles(dataRoot, backendId, channel, { gatewayEndpoint } = {}) {
  bundledPlugins.get(backendId)?.services.sync?.({
    dataRoot, backendId, channel, gatewayEndpoint, channelHomeDir, cleanChannelHome,
  });
}

export function resolveAcpChannelEnv({ dataRoot, backendId, channel, key, gatewayEndpoint }) {
  if (!channel) return {};
  const isGateway = Boolean(gatewayEndpoint);
  if (channel.transport === 'gateway' && !isGateway) return {};
  const effectiveKey = isGateway ? gatewayEndpoint.token : key;
  if (!effectiveKey) return {};
  const primaryModel = primaryModelOf(channel);
  const extra = channel.extraEnv ?? {};

  const env = bundledPlugins.get(backendId)?.services.environment;
  if (env) return env({ backendId, dataRoot, channel, gatewayEndpoint, channelHomeDir, primaryModel, effectiveKey, extra, isGateway });

  if (customChannel(backendId)) {
    if (isGateway) {
      return {
        OPENAI_BASE_URL: gatewayEndpoint.v1Url,
        OPENAI_API_KEY: effectiveKey,
        ANTHROPIC_BASE_URL: gatewayEndpoint.rootUrl,
        ANTHROPIC_AUTH_TOKEN: effectiveKey,
        ANTHROPIC_API_KEY: effectiveKey,
        GEMINI_API_KEY: effectiveKey,
        GOOGLE_GEMINI_BASE_URL: gatewayEndpoint.rootUrl,
        ...(primaryModel ? { OPENAI_MODEL: primaryModel, ANTHROPIC_MODEL: primaryModel, GEMINI_MODEL: primaryModel } : {}),
        ...extra,
      };
    }
    const env = {};
    const endpoints = channel.endpoints ?? {};
    if (endpoints.openai !== undefined || endpoints.responses !== undefined) {
      env.OPENAI_BASE_URL = endpoints.openai || endpoints.responses || OPENAI_DEFAULT;
      env.OPENAI_API_KEY = effectiveKey;
      if (primaryModel) env.OPENAI_MODEL = primaryModel;
    }
    if (endpoints.anthropic !== undefined) {
      env.ANTHROPIC_BASE_URL = endpoints.anthropic || ANTHROPIC_DEFAULT;
      if (channel.authHeader === 'x-api-key') {
        env.ANTHROPIC_API_KEY = effectiveKey;
        env.ANTHROPIC_AUTH_TOKEN = undefined;
      } else {
        env.ANTHROPIC_AUTH_TOKEN = effectiveKey;
        env.ANTHROPIC_API_KEY = undefined;
      }
      if (primaryModel) env.ANTHROPIC_MODEL = primaryModel;
    }
    if (endpoints.gemini !== undefined) {
      env.GEMINI_API_KEY = effectiveKey;
      if (endpoints.gemini) env.GOOGLE_GEMINI_BASE_URL = endpoints.gemini;
      if (primaryModel) env.GEMINI_MODEL = primaryModel;
    }
    return { ...env, ...extra };
  }

  return {};
}
