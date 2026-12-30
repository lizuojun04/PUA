import { createReadStream } from 'node:fs';
import { readdir } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { pipeline } from 'node:stream/promises';
import * as zlib from 'node:zlib';
import { sessionEvent } from '../../dsh-events.js';

function projectKey(cwd) {
  const name = cwd.replace(/[/\\:]+/g, '-').replace(/[^A-Za-z0-9._-]/g,
    ch => '~' + ch.charCodeAt(0).toString(16).toUpperCase().padStart(4, '0')).replace(/^-+/, '');
  return '--' + (name || 'root').slice(0, 251) + '--';
}

async function readLog(path, id, cwd) {
  const input = createReadStream(path);
  const streams = [input];
  if (path.endsWith('.zstd')) streams.push(zlib.createZstdDecompress());
  const events = [];
  await pipeline(...streams, async source => {
    let header = false;
    for await (const line of createInterface({ input: source, crlfDelay: Infinity })) {
      if (!line) continue;
      const row = JSON.parse(line);
      if (!header) {
        if (row.type !== 'session' || row.id !== id || (cwd && row.cwd && row.cwd !== cwd)) throw new Error('Unexpected session header');
        header = true;
        continue;
      }
      const event = sessionEvent(row);
      if (event) events.push(event);
    }
  });
  return events;
}

export async function replayDsh(events, id, home = process.env.DSH_HOME || join(homedir(), '.dsh')) {
  if (!/^[a-zA-Z0-9_-]+$/.test(id) || events.some(e => e.type === 'user.message' || e.type === 'assistant.message')) return { events };
  const root = join(home, 'sessions');
  const cwd = events.find(e => e.type === 'session.ready')?.cwd;
  try {
    const projects = cwd ? [projectKey(cwd)] :
      (await readdir(root, { withFileTypes: true })).filter(d => d.isDirectory()).map(d => d.name);
    for (const project of projects) {
      const dir = join(root, project, id);
      const names = await readdir(dir).catch(error => {
        if (error.code === 'ENOENT') return [];
        throw error;
      });
      const file = names.find(name => /^session\.v4\.jsonl(?:\.zstd)?$/.test(name));
      if (!file) continue;
      const history = await readLog(join(dir, file), id, cwd);
      const seq = history.findLast(e => e.seq != null)?.seq ?? 0;
      const turn = history.reduce((n, e) => Math.max(n, e.turn ?? 0), 0);
      return { events: [...events, ...history], append: batch => batch.map(e => ({
        ...e, ...(e.seq != null && { seq: e.seq + seq }), ...(e.turn != null && { turn: e.turn + turn }),
      })) };
    }
  } catch (error) {
    if (error.code !== 'ENOENT') return { events: [...events, { type: 'notice', level: 'warning',
      text: 'Unable to read native session history (' + (error.code ?? 'invalid session log') + ').' }] };
  }
  return { events };
}
