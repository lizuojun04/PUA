import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';

// Only the private Node distribution shipped by PUA owns a global package prefix.
const prefix = dirname(dirname(process.execPath));
export const managedPrefix = process.platform === 'linux' && existsSync(join(prefix, 'pua-tools/package.json'))
  ? prefix : undefined;
