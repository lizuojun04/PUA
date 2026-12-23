import { randomUUID } from 'node:crypto';
import { appendFileSync, existsSync, mkdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { basename, extname, join } from 'node:path';
import { AgentError } from './errors.js';

function fileName(name) {
  const leaf = name.split(/[\\/]/).pop().replace(/[\x00-\x1f\x7f]/g, '').trim();
  if (!leaf || leaf === '.' || leaf === '..' || leaf.length > 200) throw new AgentError('bad-request', 'name is not a file name');
  return leaf;
}

export class FileUploads {
  #root;
  #dir;
  #unfinished = new Map();

  constructor(cwd) {
    this.#root = join(cwd, '.pua');
    this.#dir = join(this.#root, 'uploads');
  }

  put({ name, data, upload, more }) {
    let part = this.#unfinished.get(upload);
    if (upload !== undefined && (!part || part.ended)) throw new AgentError('not-found', 'this upload is not in progress');
    if (!part) {
      const id = randomUUID();
      part = { id, name: fileName(name), file: join(this.#dir, `.${id}.part`) };
      mkdirSync(this.#dir, { recursive: true });
      const ignore = join(this.#root, '.gitignore');
      if (!existsSync(ignore)) writeFileSync(ignore, '*\n');
      this.#unfinished.set(id, part);
    }
    appendFileSync(part.file, Buffer.from(data, 'base64'), { mode: 0o600 });
    if (more) return { upload: part.id };
    part.ended = true;
    const path = this.#free(part.name);
    renameSync(part.file, path);
    this.#unfinished.delete(part.id);
    return { path };
  }

  #free(name) {
    const ext = extname(name), stem = basename(name, ext);
    for (let n = 1; ; n++) {
      const path = join(this.#dir, n === 1 ? name : `${stem}-${n}${ext}`);
      if (!existsSync(path)) return path;
    }
  }

  dispose() {
    const failures = [];
    for (const [id, part] of this.#unfinished) {
      try {
        rmSync(part.file, { force: true });
        this.#unfinished.delete(id);
      } catch (error) {
        failures.push({ id, error });
      }
    }
    return failures;
  }
}
