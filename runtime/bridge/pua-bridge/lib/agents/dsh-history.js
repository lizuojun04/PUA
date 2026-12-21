import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';

// DSH ACP lists only an id and cwd. Its own projection distinguishes a
// session created before a failed handshake from one that received a prompt.
export async function dshHistory(rows, home = process.env.DSH_HOME || join(homedir(), '.dsh')) {
  const summaries = await Promise.all(rows.map(async row => {
    if (!/^[a-zA-Z0-9_-]+$/.test(row.id)) return row;
    const path = join(home, 'storages', 'session_projcache', 'sessions', row.id + '.json');
    try {
      const { record } = JSON.parse(await readFile(path, 'utf8'));
      if (record?.identity?.cwd !== row.cwd) return row;
      const metadata = record.rows?.sessionListMetadata?.val;
      const title = row.title || record.rows?.title?.val;
      if (metadata?.blank === true && !title && !record.identity.inheritedEventCount) return null;
      const createdAt = row.createdAt || record.identity.createdAt;
      return { ...row, title: typeof title === 'string' ? title : '', createdAt,
        updatedAt: row.updatedAt || metadata?.lastPromptAt || createdAt };
    } catch {
      // The cache is optional. Keep the ACP entry if the index is rebuilding.
      return row;
    }
  }));
  return summaries.filter(Boolean);
}
