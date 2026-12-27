import { join } from 'node:path';
import { homedir } from 'node:os';

export const puaHome = () => join(homedir(), '.pua');
export const mobileAgents = () => join(puaHome(), 'agents');
export const credentialsDir = dataRoot => join(dataRoot, 'credentials');
