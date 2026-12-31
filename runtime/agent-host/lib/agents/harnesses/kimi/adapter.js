import { nativePlugins } from './plugins.js';
import { panels, taskMonitor } from './tasks.js';
import { join } from 'node:path';
export const policy = {
  textOnlyCommands: ['compact', 'status', 'usage', 'mcp', 'tasks', 'help'],
  fullAccess: { id: 'auto', description: 'Auto · Approve sensitive operations. Explicit denials still apply.' },
  defaultModes: ['default', 'plan', 'yolo'],
  nativePlugins, panels, acpExtension: taskMonitor,
  forkAnchor: (user,reply) => ({userId:user?.id,replyId:reply.anchor}),
  mcpSources({ add, home, env }) {
    add(join(env.KIMI_CODE_HOME || join(home, '.kimi-code'), 'mcp.json'));
  },
};
