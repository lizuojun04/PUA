import { lstat, open, readdir } from 'node:fs/promises';
import { constants } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export function agyImageRoot(sessionId, home = homedir()) {
  if (/^[\da-f-]+$/i.test(sessionId)) return join(home, '.gemini', 'antigravity-cli', 'brain', sessionId);
}

export function agyCommands(session, home) {
  const dir = agyImageRoot(session.ref.sessionId, home);
  if (!dir) return [];
  return [{
    name: 'artifact', description: 'Review session artifacts', argumentHint: '[number]',
    async execute(arg) {
      let entries;
      try {
        if (!(await lstat(dir)).isDirectory()) return 'No artifacts in this session.';
        entries = await readdir(dir, { withFileTypes: true });
      } catch (error) {
        if (error.code === 'ENOENT') return 'No artifacts in this session.';
        throw error;
      }
      // Only published artifacts, never scratch files, uploaded inputs or internal logs.
      const files = new Set(entries.filter(e => e.isFile()).map(e => e.name));
      const names = [...files].filter(name => files.has(name + '.metadata.json')).sort();
      if (!names.length) return 'No artifacts in this session.';
      if (!arg && names.length > 1)
        return names.map((name, i) => (i + 1) + '. ' + name).join('\n') + '\n\nUse /artifact <number> to review.';
      const name = names[Number(arg || '1') - 1];
      if (!name) throw Error('Choose an artifact number from 1 to ' + names.length + '.');
      if (!/\.(md|txt|markdown)$/i.test(name)) return join(dir, name);
      const file = await open(join(dir, name), constants.O_RDONLY | constants.O_NOFOLLOW);
      try {
        if ((await file.stat()).size > 512 * 1024) return join(dir, name);
        return '## ' + name + '\n\n' + await file.readFile('utf8');
      } finally { await file.close(); }
    },
  }];
}
