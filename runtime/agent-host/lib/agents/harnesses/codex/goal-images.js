import { randomUUID } from 'node:crypto';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';

// https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/tui/src/goal_files.rs
export function goalImages(env) {
  const root = resolve(env.CODEX_HOME || join(homedir(), '.codex'), 'attachments');
  return async (goals, text, images, marks) => {
    const dir = join(root, randomUUID());
    await mkdir(root, { recursive: true, mode: 0o700 });
    await mkdir(dir, { mode: 0o700 });
    const save = async (name, data) => {
      const path = join(dir, name);
      await writeFile(path, data, { flag: 'wx', mode: 0o600 });
      return path;
    };
    try {
      const bytes = Buffer.from(text);
      let objective = '', start = 0;
      const refs = [];
      for (const [i, image] of images.entries()) {
        const path = await save(`image-${i + 1}.${image.mediaType.slice(6)}`, image.bytes);
        const offset = marks[i];
        if (offset == null) {
          refs.push(`- [Image #${i + 1}]: ${path}`);
          continue;
        }
        if (!Number.isSafeInteger(offset) || offset < start || offset > bytes.length || (bytes[offset] & 0xc0) === 0x80)
          throw Error('Invalid image position in goal');
        objective += bytes.toString('utf8', start, offset) + 'image file: ' + path;
        start = offset;
      }
      objective += bytes.toString('utf8', start);
      if (refs.length) objective += '\n\nReferenced image files:\n' + refs.join('\n');
      if ([...objective].length > 4000) {
        const path = await save('goal-objective.md', objective);
        objective = `Read the Codex goal objective file at ${path} before continuing.`;
      }
      await goals.set(objective);
    } catch (err) {
      await rm(dir, { recursive: true, force: true });
      throw err;
    }
  };
}
