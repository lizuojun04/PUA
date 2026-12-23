import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';

const prefix = dirname(dirname(process.execPath));
export const managedPrefix = process.platform === 'linux' && existsSync(join(prefix, 'pua-tools/package.json'))
  ? prefix : undefined;
