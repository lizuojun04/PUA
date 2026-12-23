import { existsSync, readFileSync, writeFileSync } from 'node:fs';

export function writeGenerated(path, text) {
  if (!existsSync(path) || readFileSync(path, 'utf8') !== text) writeFileSync(path, text);
}
