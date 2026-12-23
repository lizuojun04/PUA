import { readFileSync } from 'node:fs';
import { join } from 'node:path';
const config = JSON.parse(readFileSync(process.env.OHOS_932_CONFIG, 'utf8'));
process.env.DSH_GO_OHOS_SIM_ADDONS = JSON.stringify([
  'libdsh_flock.so', 'libdsh_require_builtin.so',
  'libdsh_workspace_grants.so', 'workspace-publisher.node',
].map(name => join(config.nativeDirectory, name)));
await import('../../ohos/sim/preload.mjs');
if (config.scenario === 'retirement-fault' && (await import('node:worker_threads')).isMainThread) {
  const { createRequire } = await import('node:module');
  const binding = createRequire(join(config.payload, 'package.json'))('@pua/ohos-native').load('workspace-grants').binding;
  const retire = binding.retire;
  binding.retire = token => { retire(token); return 0; };
}
