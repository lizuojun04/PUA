import { readFile } from 'node:fs/promises';

const pins = JSON.parse(await readFile(new URL('../../patches/pins.json', import.meta.url), 'utf8'));
const files = pins.patches['pi-ai.diff']['0.3.0-rc.2'];
export const piAiCoreSourcePins = Object.freeze(Object.fromEntries(Object.entries(files)
  .filter(([file]) => file.endsWith('.js'))
  .map(([file, hash]) => [file.slice('node_modules/@earendil-works/pi-ai/'.length), hash.after])));
