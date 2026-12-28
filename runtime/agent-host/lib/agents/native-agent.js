import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { bundledPlugins } from './harness-plugins.js';

export async function nativeAgent(root, [name, session, ...rest]) {
  const choices = [...bundledPlugins.values()].filter(p => p.services.native);
  const plugin = choices.find(p => p.slug === name);
  if (!plugin || rest.length || session?.startsWith('-'))
    throw new Error('Usage: pua native ' + choices.map(p => p.slug).join('|') + ' [SESSION]');
  const { args, env } = await plugin.services.native({ name, session, root, env: { ...process.env } });
  const child = spawn(name, args, { env, stdio: 'inherit' });
  const [code] = await once(child, 'exit');
  process.exitCode = code ?? 1;
}
