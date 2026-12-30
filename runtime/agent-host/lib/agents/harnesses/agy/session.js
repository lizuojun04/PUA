import { artifacts } from './artifacts.js';
import { panel, text } from '../../session-panels.js';

export function metadata() {
  const info = new Map();
  function record(payload) {
    const meta = payload?._meta?.antigravity;
    if (!meta) return;
    for (const key of ['tier', 'autoReview', 'turnUsage']) {
      if (meta[key] == null) {
        if (key in meta) info.delete(key);
      } else info.set(key, meta[key]);
    }
  }
  return {
    update({ params, sessionId }) {
      if (params?.sessionId && params.sessionId !== sessionId) return;
      record(params);
      record(params?.update);
    },
    capabilities({ init, state, sessionId, env }) {
      record(init);
      record(state);
      const flags = init.agentCapabilities?._meta?.antigravity;
      const advertised = flags?.tier || flags?.autoReview || flags?.turnUsage;
      const native = { info, advertised };
      if (init.agentInfo?.name !== 'Antigravity ACP Server') return { native };
      native.artifacts = artifacts(env?.HOME, sessionId);
      return {
        native, steerByPrompt: true,
        forkPoint(messageId) {
          if (!/^step-\d+$/.test(messageId)) throw new Error('Antigravity did not identify this reply');
          return { _meta: { jetbrains: { air: { fork: { version: 1, messageId } } } } };
        },
      };
    },
  };
}

export function sessionInfo({ info, advertised }) {
  if (!advertised && !info?.size) return [];
  return [panel('session-info', 'Native session metadata', () => ({
    title: 'Session information',
    components: !info.size ? [text('Status', 'No session data reported yet.')] : [...info].map(([key, value]) => text(key, typeof value === 'object' ? JSON.stringify(value, null, 2) : String(value))),
  }))];
}
