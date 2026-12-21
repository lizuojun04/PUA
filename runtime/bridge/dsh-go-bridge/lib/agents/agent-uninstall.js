// Never uninstall a command just because PATH, a CLI override or WSL found it.
// The bundled phone runtime uses a private /usr/local (opt/node/etc/npmrc).
import { existsSync, lstatSync, readFileSync } from 'node:fs';
import { rm, unlink } from 'node:fs/promises';
import { join } from 'node:path';
import { managedPrefix } from './managed-prefix.js';
import { installationOf } from './agent-install.js';
import { claudeSdkDir } from './claude-sdk.js';
import { AgentError } from './errors.js';
import { managerCommand, runManager } from './package-install.js';

const root = process.env.DSH_GO_DIRECT_ROOTFS || '/';
const phonePrefix = process.env.DSH_GO_RUNTIME_ROOT && existsSync(join(root, 'etc/dsh-app/dsh-web.patch.yml'))
  ? join(root, 'usr/local') : null;

export const installPrefix = managedPrefix ?? phonePrefix;

function localPackage(prefix, name) {
  const dir = join(prefix, 'lib/node_modules', name);
  try {
    return lstatSync(dir).isDirectory() && JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8')).name === name;
  } catch {
    return false;
  }
}

export function uninstallPlan(id, dataRoot, prefix = managedPrefix ?? phonePrefix) {
  if (id === 'claude') {
    const dir = claudeSdkDir(dataRoot);
    if (lstatSync(dir, { throwIfNoEntry: false })?.isDirectory()) {
      return { target: 'Claude Agent SDK', remove: () => rm(dir, { recursive: true }) };
    }
    return;
  }
  if (!prefix) return;
  if (id === 'acp:agy') {
    const file = join(prefix, 'bin/agy');
    if (lstatSync(file, { throwIfNoEntry: false })?.isFile()) {
      return { target: managedPrefix ? file : '/usr/local/bin/agy', remove: () => unlink(file) };
    }
    return;
  }
  const spec = installationOf(id);
  if (spec?.kind !== 'npm-global') return;
  const names = spec.packages.map(pkg => pkg.name).filter(name => localPackage(prefix, name));
  if (!names.length) return;
  return {
    target: names.join(', '),
    async remove(signal) {
      const npm = managerCommand('npm');
      if (!npm) throw new AgentError('uninstall-failed', 'npm is unavailable');
      const result = await runManager(npm, [
        'uninstall', '--global', '--prefix', prefix, '--ignore-scripts', '--no-audit', '--no-fund', ...names,
      ], { signal });
      if (result.code !== 0 || names.some(name => localPackage(prefix, name))) {
        throw new AgentError('uninstall-failed', result.tail.at(-1) || 'npm did not remove the selected packages');
      }
    },
  };
}
