import { join } from 'node:path';
export const policy = {
  mcpSources({ add, home, env }) {
    add(join(env.KIMI_SHARE_DIR || join(home, '.kimi'), 'mcp.json'));
  },
};
