import { randomBytes } from 'node:crypto';
import { AgentError } from '../../errors.js';

const nameOf = entry => Array.isArray(entry) ? entry[0] : entry;

export async function manageConfig(request, action, target) {
  const read = async () => (await request()).plugin ?? [];
  const plugins = await read();
  if (action === 'list')
    return plugins.map(nameOf).join('\n') || 'No plugins in the global configuration.';
  if (plugins.filter(p => nameOf(p) === target).length !== 1)
    throw new AgentError('plugin-failed', 'Choose one exact entry from the global plugin list.');
  await request({ plugin: plugins.filter(p => nameOf(p) !== target) });
  if ((await read()).some(p => nameOf(p) === target))
    throw new AgentError('plugin-failed', 'OpenCode kept the plugin enabled.');
  return 'Removed from global configuration. Reopen affected sessions.';
}

export const nativePlugins = {
  prefix: ['plugin','--pure'],
  verbs: { list: [], install: ['{target}', '--global'], uninstall: ['{target}'], update: ['{target}', '--global', '--force'] },
  service({action, target}) {
    if (action !== 'list' && action !== 'uninstall') return;
    const password = randomBytes(32).toString('base64url');
    const authorization = 'Basic ' + Buffer.from('opencode:' + password).toString('base64');
    return {
      args: ['serve', '--pure', '--hostname', '127.0.0.1', '--port', '0'],
      env: { OPENCODE_SERVER_USERNAME:'opencode', OPENCODE_SERVER_PASSWORD:password },
      async receive(line, signal) {
        const match = /^opencode server listening on (http:\/\/127\.0\.0\.1:\d+)\s*$/.exec(line);
        if (!match) return;
        return manageConfig(async patch => {
          const reply = await fetch(match[1] + '/global/config', { signal, redirect:'error',
            headers:{ authorization, 'Content-Type':'application/json' },
            ...(patch && { method:'PATCH', body:JSON.stringify(patch) }) });
          if (!reply.ok) throw new AgentError('plugin-failed', 'OpenCode rejected the global configuration request.');
          return reply.json();
        }, action, target);
      },
    };
  },
};
