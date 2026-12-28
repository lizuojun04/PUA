import { agyCommands, agyImageRoot } from './agy-artifacts.js';
import { inspectAgy } from './native-agent.js';
import { agyHistory } from './agy-history.js';
import { agyUsage, invalidateAgyUsage } from './agy-usage.js';
import { sharedCodex, daemonEnv } from './codex-runtime.js';
import { inspectCodex } from './codex-maintenance.js';
import { codexImage, codexPreview } from './codex-preview.js';
import { dshReplay, steerDsh } from './dsh-steer.js';
import { dshHistory } from './dsh-history.js';
import { channelAdapter } from './channel-adapters.js';
import { CHANNEL_EFFORT_LEVELS } from './channels.js';

const standard = ['default', 'bypassPermissions'];
const workspacePool = {
  launch: ({ id, shared, root, routed }) => ({
    sharedAcp: (launch, Connection) => routed() ? undefined : shared.prepare(id, launch, Connection, root),
  }),
};

const adapters = {
  claude: {
    steer: true,
    startupDiagnostic: ({ text }) => /^Claude (?:CLI|Agent SDK) \S+ (?:is not validated|differs from the validated)/u.test(text),
    instructionFile: 'CLAUDE.md', apiKeyForm: 'anthropic', loginCode: 'paired', modeCommand: 'permissions',
    defaultModes: ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
    modelLabel: raw => raw,
  },
  codex: {
    steer: true,
    startupDiagnostic: ({ key, text }) => key === 'codex-drift' ||
      /^Codex is ignoring \d+ unrecognized configuration settings?\b/i.test(text),
    apiKeyForm: 'responses', signOutBeforeLogin: true, modeCommand: 'approvals',
    defaultModes: ['read-only', 'auto', 'full-access'],
    launch: () => ({ sharedCodex }),
    inspect: ({ login, row, env, args, module, signal }) => (login || row?.installed)
      ? inspectCodex(login ? login.codexFile() : row.executablePath, daemonEnv(env, args), module, signal)
      : undefined,
    stop: module => module?.closeAllCodexHubs?.(),
    image: (session, id) => /#\d+$/.test(id) ? codexImage(session, id) : undefined,
    preview: codexPreview, previewBeforeWake: true,
    forkAnchor: (user) => user?.anchor,
  },
  'acp:agy': {
    commands: agyCommands, imageRoot: agyImageRoot,
    ...workspacePool, modeCommand: 'mode', apiKeyForm: 'key', featured: true,
    defaultModes: ['default', 'accept-edits', 'auto', 'plan', 'bypassPermissions'],
    environment: env => ({ ...env, AGY_ENABLE_SHARED_SERVER: '0' }),
    inspect: ({ login, row, env, locate, phone, kind }) =>
      !phone && (login || kind === 'reload' || kind === 'update') ? inspectAgy(row?.executablePath ?? locate(), env) : undefined,
    history: async (events, id) => ({ events: await agyHistory(events, id) }),
    usage: agyUsage, invalidateUsage: invalidateAgyUsage,
  },
  'acp:opencode': { ...workspacePool, modelId: (label, channel) => 'pua-' + channel.id + '/' + label },
  'acp:pi': { apiKeyForm: 'endpoint' },
  'acp:zcode': { installNotice: 'thirdParty' },
  'acp:dsh': {
    defaultModes: standard, channelEffortLevels: CHANNEL_EFFORT_LEVELS, emptyEffort: true,
    environment: env => env.HTTPS_PROXY ? { ...env, ALL_PROXY: env.HTTPS_PROXY, all_proxy: env.HTTPS_PROXY } : env,
    modelId: label => JSON.stringify(['pua', label]),
    title: row => row.title?.source === 'fallback' ? '' : row.title?.text,
    summaries: dshHistory,
    history: async (events, id, inbox) => {
      if (!inbox || events.some(event => event.type === 'user.message')) return { events };
      const replay = await dshReplay(inbox, id);
      return { events: events.concat(replay.events), append: replay.append };
    },
    steerText: steerDsh,
  },
  dsh: { steer: true, defaultModes: standard, modelId: label => 'pua/' + label, bundled: true },
};

export function adapterPolicy(id, policy) {
  const kind = id.startsWith('acp:') ? 'acp' : 'native';
  return { kind, channelBinding: !!channelAdapter(id), queueInHub: kind === 'acp', steer: false, custom: id.startsWith('acp:custom-'), ...adapters[id], ...policy };
}

export function describeHarness(policy, { installable, custom, bundled }) {
  return {
    hostLogin: !!policy.managedLogin, logout: policy.logout, logoutNotice: policy.logoutNotice,
    loginHint: policy.loginHint, channelBinding: policy.channelBinding,
    installable, sessionSource: policy.sessionChannel, bundled: Boolean(bundled || policy.bundled),
    steer: policy.steer, supportsApiKey: !!policy.apiKeyForm, apiKeyForm: policy.apiKeyForm,
    signOutBeforeLogin: policy.signOutBeforeLogin, loginCode: policy.loginCode,
    supportsPreviewBeforeWake: policy.previewBeforeWake, supportsUsage: !!policy.usage,
    channelEffortLevels: policy.channelEffortLevels, defaultModes: policy.defaultModes,
    modeCommand: policy.modeCommand, multiple: policy.multiple, component: policy.component, installNotice: policy.installNotice,
    featured: policy.featured, executableOverride: !custom && !policy.multiple && !bundled && !policy.bundled,
  };
}

export function channelOptions(policy, channel) {
  const options = new Map();
  for (const raw of [channel.modelSlots?.default, ...channel.models].filter(Boolean)) {
    const label = policy.modelLabel?.(raw) ?? raw.replace(/\[1m\]$/i, '');
    const id = policy.modelId?.(label, channel) ?? label;
    options.set(id, { id, label });
  }
  return [...options.values()];
}
