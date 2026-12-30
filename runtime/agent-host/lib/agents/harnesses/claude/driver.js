import { linkChallenge, hostCommand } from '../../login-process.js';
import { claudeSdkInstalledVersion, claudeSdkDir, installClaudeSdk } from '../../claude-sdk.js';
import { lstatSync } from 'node:fs';
import { rm } from 'node:fs/promises';

export const canRecreate = error => /No Claude session .* in the local session store/i.test(error.message);

export const login = {
  view: { backend: 'claude', method: 'paste-code', command: 'claude auth login', login: true },
  status: ['auth','status'], logout: ['auth','logout'],
  args: ['auth','login'], stdin: 'pipe', challenge: linkChallenge(['claude.com','claude.ai','platform.claude.com']),
  resolve(options, bundledClaude) {
    try {
      return hostCommand('claude', 'Claude Code', options);
    } catch (error) {
      if (options.overridePath) throw error;
      const file = bundledClaude?.();
      if (file) return [file];
      throw error;
    }
  },
};

export const distribution = {
  packages: ['@anthropic-ai/claude-agent-sdk'],
  spec: ({kind}, module) => ({ kind, version: module.CLAUDE_SDK_VERSION }),
  installed({root,spec}) {
    const current = claudeSdkInstalledVersion(root);
    if (current) return { current, spec, managed: true, packages: ['@anthropic-ai/claude-agent-sdk'] };
  },
  uninstall({dataRoot}) {
    const dir = claudeSdkDir(dataRoot);
    if (lstatSync(dir, { throwIfNoEntry: false })?.isDirectory()) {
      return { target: 'Claude Agent SDK', remove: () => rm(dir, { recursive: true }) };
    }
  },
  async run({dataRoot,spec,signal,onProgress}) {
    const result = await installClaudeSdk(dataRoot, spec.version, { signal, onProgress });
    if (signal.reason?.name === 'TimeoutError' && !result.ok && Array.isArray(result.tail) && result.tail.length > 0) {
      result.tail[result.tail.length - 1] = 'SDK installation timed out.';
    }
    return result;
  },
};

const VALID_ENV_KEY = /^[A-Za-z_][A-Za-z0-9_]*$/u;

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const CLAUDE_SLOT_ENV = [
  ['default', 'ANTHROPIC_MODEL'],
  ['opus', 'ANTHROPIC_DEFAULT_OPUS_MODEL'],
  ['sonnet', 'ANTHROPIC_DEFAULT_SONNET_MODEL'],
  ['haiku', 'ANTHROPIC_DEFAULT_HAIKU_MODEL'],
  ['fast', 'ANTHROPIC_DEFAULT_FABLE_MODEL'],
  ['subagent', 'CLAUDE_CODE_SUBAGENT_MODEL'],
];
function claudeEnvOf({ model, modelSlots, headers, extraEnv, gateway }) {
  const env = {};
  if (isObject(extraEnv)) {
    for (const [k, v] of Object.entries(extraEnv)) {
      if (VALID_ENV_KEY.test(k) && typeof v === 'string') env[k] = v;
    }
  }
  const fallback = modelSlots?.default || model;
  for (const [slot, envKey] of CLAUDE_SLOT_ENV) {
    const value = modelSlots?.[slot] || fallback;
    if (value) env[envKey] = value;
  }
  if (!gateway && isObject(headers) && Object.keys(headers).length > 0) {
    env.ANTHROPIC_CUSTOM_HEADERS = Object.entries(headers).map(([k, v]) => `${k}: ${v}`).join('\n');
  }
  return Object.keys(env).length > 0 ? env : undefined;
}

export const keys = {
  stores: (module, dir, debug) => ({
    channels: module.fileClaudeChannels(dir, debug), prefs: module.fileClaudePrefs(dir, debug),
  }),
  model: channel => channel.env?.ANTHROPIC_MODEL,
  serialize({ id, name, tokenRef, url, model, models, modelSlots, headers, extraEnv, gateway }) {
    const env = claudeEnvOf({ model, modelSlots, headers, extraEnv, gateway });
    return { id, name, baseUrl: url.replace(/\/$/, ''), tokenRef, ...(env ? { env } : {}) };
  },
};
