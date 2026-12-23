import { join } from 'node:path';
import { bundledPackage } from './bundled-package.js';
import { DshEngine } from './dsh.js';
import { prepareChannelCredentials } from '../agents/api-keys.js';
import { DshBackend } from './dsh-backend.js';

export async function mobileHarnesses(opt, args, dir) {
  prepareChannelCredentials({ create: false });
  const profile = args.map(arg => arg === '/opt/dsh-app/phone/phone.patch.yml'
    ? '/opt/dsh-app/phone/agent-presets.patch.yml' : arg);
  return [new DshBackend(new DshEngine([
    '--import=' + join(opt, 'pua/local-web.mjs'),
    join(opt, 'dsh/node_modules/@deepseek-ai/dsh/lib/bin.js'), ...profile,
  ]), await bundledPackage(join(opt, 'dsh'), dir, '@deepseek-ai/dsh'))];
}
