import { join } from 'node:path';
import { DshEngine } from './dsh.js';
import { DshBackend } from './dsh-backend.js';

// Composition root for bundled Android backends. CLI presets and user-supplied
// ACP commands enter through the same AgentHub registry.
export function mobileHarnesses(opt, args) {
  const profile = args.map(arg => arg === '/opt/dsh-app/phone/phone.patch.yml'
    ? '/opt/dsh-app/phone/agent-presets.patch.yml' : arg);
  return [new DshBackend(new DshEngine([
    '--import=' + join(opt, 'dsh-go/local-web.mjs'),
    join(opt, 'dsh/node_modules/@deepseek-ai/dsh/lib/bin.js'), ...profile,
  ]))];
}
