import { adapterPolicy } from './harness-policy.js';
import { resolveHome } from './oauth-files.js';

export function detectOAuth(backendId, { env = process.env, home, dataDir, cachedStatus } = {}, policy = adapterPolicy(backendId)) {
  return policy.detectOAuth?.(env, resolveHome(env, home), dataDir, cachedStatus) ?? { status: 'unknown' };
}
