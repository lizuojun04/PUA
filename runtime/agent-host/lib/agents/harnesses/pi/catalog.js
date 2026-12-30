import { spawnSync } from 'node:child_process';
import { unlink } from 'node:fs/promises';
import { readFileSync, realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';

async function manager(entry) {
  for (let dir = dirname(realpathSync(entry)); dir !== dirname(dir); dir = dirname(dir)) {
    let pkg;
    try { pkg = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8')); }
    catch { continue; }
    if (pkg.name === '@earendil-works/pi-coding-agent')
      return (await import(pathToFileURL(join(dir, pkg.main)).href)).SessionManager;
  }
  throw new Error('Cannot find the Pi SDK beside this executable');
}

async function run({ entry, op, cwd, sessionId, title, anchor, limit }) {
  const sessions = await manager(entry);
  if (op === 'list') {
    const rows = cwd ? await sessions.list(cwd) : await sessions.listAll();
    return rows.map(row => ({ id: row.id, cwd: row.cwd, title: { text: row.name || row.firstMessage },
      createdAt: +row.created, updatedAt: +row.modified }));
  }
  const file = cwd && sessions.findById(cwd, sessionId) ||
    (await sessions.listAll()).find(row => row.id === sessionId)?.path;
  if (!file) throw new Error('Unknown Pi session');
  const source = sessions.open(file);
  if (source.getSessionId() !== sessionId) throw new Error('Unexpected Pi session');
  if (op === 'locate') return { file, cwd: source.getCwd() };
  if (op === 'delete') {
    const result = spawnSync('trash', [file], { stdio:'ignore' });
    if (result.status !== 0) await unlink(file).catch(error => { if (error.code !== 'ENOENT') throw error; });
    return true;
  }
  const branch = source.getBranch();
  if (op === 'preview') return { entries: branch.slice(-limit), hasEarlier: branch.length > limit };
  if (op !== 'fork') throw new Error('Unknown catalog request');
  const matches = branch.filter(e => e.type === 'message' && e.message.role === 'assistant' &&
    (anchor === 'entry:' + e.id || anchor === 'time:' + e.message.timestamp));
  if (matches.length !== 1) throw new Error('No unique assistant reply for this branch');
  source.createBranchedSession(matches[0].id);
  source.appendSessionInfo(title);
  return { sessionId: source.getSessionId() };
}

process.once('message', payload => run(payload).then(
  result => process.send({ result }), e => process.send({ error: e.message })));
