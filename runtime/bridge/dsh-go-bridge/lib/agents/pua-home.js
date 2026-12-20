import { cpSync, existsSync, lstatSync, mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { homedir } from 'node:os';

// Publish the snapshot only after a complete copy. Never import a live process, its token or lock.
export function adoptAgents(target, source) {
  if (existsSync(target) || !existsSync(source)) return;
  mkdirSync(dirname(target), {recursive:true,mode:0o700});
  const staging = mkdtempSync(join(dirname(target), '.import-'));
  try {
    cpSync(source, staging, {
      recursive:true, verbatimSymlinks:true,
      filter: path => {
        if (['host.json', 'host.json.lock', 'logs', 'tmp'].some(name => path === join(source, name))) return false;
        const item = lstatSync(path);
        return item.isDirectory() || item.isFile() || item.isSymbolicLink();
      },
    });
    writeFileSync(join(staging,'.imported'), '1', {mode:0o600});
    renameSync(staging, target);
  } finally { rmSync(staging,{recursive:true,force:true}); }
}

export function mobileAgents() {
  const home = process.env.DSH_HOME?.trim() || join(homedir(), '.dsh');
  const target = join(home, 'pua', 'agents');
  adoptAgents(target, join(home, 'dsh-go', 'agents'));
  return target;
}
