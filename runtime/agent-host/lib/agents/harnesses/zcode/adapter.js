import { extension, panels } from './session.js';
import { sessionDeletion } from './deletion.js';
import { join } from 'node:path';
async function capabilities({ init, sessionId, request, emit }) {
  if (init.agentInfo?.name !== 'zcode-acp-server') return {};
  const call = (action, objective) => request('session/goal',
    { action, ...(objective && { objective }) }, AbortSignal.timeout(objective ? 75000 : 15000));
  let revision = 0, previous;
  async function refresh(action = 'show', objective) {
    const version = ++revision;
    const { snapshot } = await call(action, objective);
    if (version !== revision) return;
    const target = snapshot?.session?.target;
    if (target !== null && (!target?.objective || !target.status))
      throw new Error('ZCode did not return a goal snapshot');
    const goal = target && {
      id: target.targetId ?? sessionId, objective: target.objective, phase: target.status,
      budget: { tokensUsed: target.tokensUsed, tokenBudget: target.tokenBudget, timeUsedSeconds: target.timeUsedSeconds },
    };
    const signature = JSON.stringify(goal);
    if (signature === previous) return;
    previous = signature;
    emit([goal ? { type: 'goal.change', operation: 'update', goal } : { type: 'goal.change', operation: 'clear' }]);
  }
  const get = () => refresh();
  try { await get(); }
  catch (error) {
    if (error.code !== -32601) emit([{ type: 'notice', level: 'warning', text: error.message }]);
    return {};
  }
  const goals = { get };
  for (const action of ['set', 'replace', 'pause', 'resume', 'clear']) {
    goals[action] = objective => refresh(action, objective);
  }
  return { goals };
}

const readings = new WeakMap();
async function usage(hub, refresh) {
  const current = readings.get(hub);
  if (current && (current.pending || (!refresh && current.until > Date.now()))) return current.result;
  const entry = { pending: true };
  entry.result = hub.inspectAgent('zcode', async (init, request) => {
    if (init.agentInfo?.name !== 'zcode-acp-server') throw new Error('Usage not supported by this server');
    const stats = await request('account/usage_stats', {});
    return allowances(stats);
  }).then(rows => {
    entry.until = Date.now() + 30000;
    return rows;
  }).finally(() => { entry.pending = false; });
  readings.set(hub, entry);
  return entry.result;
}

export function allowances(stats) {
  const rows = [];
  for (const [name, data] of Object.entries(stats)) {
    if (data.kind !== 'success') continue;
    for (const group of data.groups ?? [{ name, buckets: data.windows ?? data.items }]) {
      for (const b of group.buckets ?? []) {
        const left = b.leftPercent ?? 100 - b.usagePercent;
        if (!Number.isFinite(left)) continue;
        const resetsAt = b.resetsAt ?? b.nextResetTime;
        const window = b.window || (/^(week|weekly)$/i.test(b.label) ? 'weekly' : b.label ?? b.key);
        rows.push({ group: group.name, window, left: Math.round(left), ...(resetsAt && { resetsAt }) });
      }
    }
  }
  return rows;
}

export const policy = {
  fullAccess: { id: 'yolo', description: 'YOLO · Skip tool approval prompts' },
  defaultModes: ['plan', 'build', 'edit', 'guarded'],
  sessionDeletion,
  nativePlugins: { program: 'zcode', prefix: ['plugins'], verbs: {
    list: ['list'], install: ['install','{target}','--yes'], uninstall: ['uninstall','{target}','--force'],
    enable: ['enable','{target}'], disable: ['disable','{target}'], update: ['update','{target}'],
    validate: ['validate','{target}'], 'marketplace-list': ['marketplace','list'],
    'marketplace-add': ['marketplace','add','{target}','--yes'],
    'marketplace-remove': ['marketplace','remove','{target}','--yes'],
    'marketplace-update': ['marketplace','update','{target}'],
  } },
  usage, invalidateUsage: hub => readings.delete(hub),
  panels, acpExtension: () => extension(capabilities),
  mcpTables: (data, project) => [{ project, table: data.mcp?.servers }],
  mcpSources({ add, home, env, workspaces, channel }) {
    for (const root of [env.ZCODE_HOME || join(home, '.zcode'), join(channel, '.zcode')])
      for (const name of ['config.json', 'setting.json']) add(join(root, 'cli', name));
    for (const cwd of workspaces)
      for (const name of ['zcode.json', '.zcode/config.json']) add(join(cwd, name), cwd);
  },
};
