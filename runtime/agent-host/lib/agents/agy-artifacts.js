import { lstat, open, readdir } from 'node:fs/promises';
import { constants } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { AgentError } from './errors.js';

export function agyImageRoot(sessionId, home = homedir()) {
  if (/^[\da-f-]+$/i.test(sessionId)) return join(home, '.gemini', 'antigravity-cli', 'brain', sessionId);
}

const changed = () => new AgentError('review-stale', 'This artifact changed. Refresh and review the current version.');
const fingerprint = stat => [stat.dev, stat.ino, stat.size, stat.mtimeNs, stat.ctimeNs].join(':');
async function read(path, stat) {
  const file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const check = async () => {
      if (fingerprint(await file.stat({ bigint: true })) !== fingerprint(stat)) throw changed();
    };
    await check();
    const bytes = await file.readFile();
    await check();
    return bytes;
  } finally { await file.close(); }
}

async function published(dir, select) {
  let entries;
  try {
    if (!(await lstat(dir)).isDirectory()) return [];
    entries = await readdir(dir, { withFileTypes: true });
  } catch (e) {
    if (e.code === 'ENOENT') return [];
    throw e;
  }
  // Never resolve a client-provided path. Only AGY's published, user-facing files qualify.
  const files = new Set(entries.filter(e => e.isFile()).map(e => e.name));
  const items = [];
  for (const id of [...files].sort()) {
    if (!files.has(id + '.metadata.json') || (select != null && select !== id)) continue;
    const path = join(dir, id), sidecar = path + '.metadata.json';
    const [file, meta] = await Promise.all([lstat(path, { bigint: true }), lstat(sidecar, { bigint: true })]);
    if (!file.isFile() || !meta.isFile()) continue;
    let info;
    try { info = JSON.parse((await read(sidecar, meta)).toString()); }
    catch (error) { if (error instanceof SyntaxError) continue; throw error; }
    if (!info || info.userFacing === false) continue;
    const version = createHash('sha256').update(fingerprint(file) + '/' + fingerprint(meta)).digest('hex');
    const item = { id, version, requested: info.requestFeedback === true, updatedAt: info.updatedAt };
    if (select != null) {
      if (typeof info.summary === 'string') item.summary = info.summary;
      if (file.size <= 2n * 1024n * 1024n && /\.(md|txt|markdown)$/i.test(id)) {
        item.text = (await read(path, file)).toString();
      } else if (file.size <= 2n * 1024n * 1024n && /\.(png|jpe?g|gif|webp|bmp)$/i.test(id)) {
        item.image = (await read(path, file)).toString('base64');
      } else item.path = path;
    }
    items.push(item);
  }
  return items;
}

export function agyCommands(session, home) {
  const dir = agyImageRoot(session.ref.sessionId, home);
  if (!dir) return [];
  return [{
    name: 'artifact', description: 'Review session artifacts', argumentHint: '[number]',
    review: {
      list: () => published(dir),
      async read(id) {
        const [item] = await published(dir, id);
        if (!item) throw changed();
        return item;
      },
      // AGY ACP finishes the plan turn without a pending permission. Feedback goes to
      // that same conversation, never to an unrelated tool authorization or a sidecar.
      feedback(item, action, comment) {
        const intent = {
          approve: 'I approve this artifact. This does not grant any tool permissions.',
          reject: 'I reject this artifact. Do not proceed with it.',
          comment: 'Review comment only. This does not grant approval.',
        }[action];
        return ['Artifact review: ' + JSON.stringify(item.id), intent, comment].filter(Boolean).join('\n\n');
      },
    },
  }];
}
