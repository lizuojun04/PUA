import { extension, panels } from './session.js';
import { join } from 'node:path';
async function capabilities({ init, sessionId, request, emit }) {
  if (init.agentInfo?.name !== 'zcode-acp-server') return {};
  const call = (action, objective) => request('session/goal',
    { action, ...(objective && { objective }) }, AbortSignal.timeout(objective ? 75000 : 15000));
  function publish(snapshot) {
    const goal = snapshot?.goal ?? snapshot;
    if (snapshot?.goal === null) {
      emit([{ type: 'goal.change', operation: 'clear' }]);
    } else if (goal?.objective && goal.status) {
      emit([{ type: 'goal.change', operation: 'update', goal: {
        id: goal.id ?? sessionId, objective: goal.objective, phase: goal.status,
      } }]);
    }
  }
  const get = async () => publish(await call('show'));
  try { await get(); }
  catch (error) {
    if (error.code !== -32601) emit([{ type: 'notice', level: 'warning', text: error.message }]);
    return {};
  }
  const goals = { get };
  for (const action of ['set', 'replace', 'pause', 'resume', 'clear']) {
    goals[action] = async objective => {
      await call(action, objective);
      await get();
    };
  }
  return { goals };
}

export const policy = {
  panels, acpExtension: () => extension(capabilities),
  mcpTables: (data, project) => [{ project, table: data.mcp?.servers }],
  mcpSources({ add, home, env, workspaces, channel }) {
    for (const root of [env.ZCODE_HOME || join(home, '.zcode'), join(channel, '.zcode')])
      for (const name of ['config.json', 'setting.json']) add(join(root, 'cli', name));
    for (const cwd of workspaces)
      for (const name of ['zcode.json', '.zcode/config.json']) add(join(cwd, name), cwd);
  },
};
