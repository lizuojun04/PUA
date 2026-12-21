import { join } from 'node:path';
import { homedir } from 'node:os';

export function mobileAgents() {
  const home = process.env.DSH_HOME?.trim() || join(homedir(), '.dsh');
  return join(home, 'pua', 'agents');
}
