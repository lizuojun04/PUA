import { join } from 'node:path';
export const policy = {
  mcpTables: (data, project) => [{ project, table: data.mcp?.servers }],
  mcpSources({ add, home, env, workspaces, channel }) {
    for (const root of [env.ZCODE_HOME || join(home, '.zcode'), join(channel, '.zcode')])
      for (const name of ['config.json', 'setting.json']) add(join(root, 'cli', name));
    for (const cwd of workspaces)
      for (const name of ['zcode.json', '.zcode/config.json']) add(join(cwd, name), cwd);
  },
};
