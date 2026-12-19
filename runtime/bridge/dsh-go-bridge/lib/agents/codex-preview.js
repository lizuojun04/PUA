import { open, readdir } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';

// The SDK refuses uncompressed rollouts above 64 MiB. Only read the
// paginated format's completed, visible messages. Never replay raw model
// inputs (they include injected instructions), reasoning or tool outputs.
export async function largeCodexPreview(sessionId, limit = 200, home = process.env.CODEX_HOME || join(homedir(), '.codex')) {
  if (!/^[a-f0-9-]{36}$/i.test(sessionId)) return;
  let path;
  for (const name of ['sessions', 'archived_sessions']) {
    const dir = join(home, name);
    const files = await readdir(dir, { recursive: true, withFileTypes: true }).catch(error => {
      if (error.code === 'ENOENT') return [];
      throw error;
    });
    for (const file of files) {
      if (!file.isFile() || !file.name.startsWith('rollout-') || !file.name.endsWith('-' + sessionId + '.jsonl')) continue;
      if (path) return;
      path = join(file.parentPath, file.name);
    }
  }
  if (!path) return;
  const file = await open(path, 'r');
  try {
    const { size } = await file.stat();
    if (size <= 64 * 1024 * 1024) return;
    const header = Buffer.alloc(1024 * 1024);
    await file.read(header, 0, header.length, 0);
    const end = header.indexOf(10);
    if (end < 0) return;
    const meta = JSON.parse(header.toString('utf8', 0, end));
    if (meta.type !== 'session_meta' || meta.payload?.id !== sessionId || meta.payload.history_mode !== 'paginated') return;
    const tail = Buffer.alloc(8 * 1024 * 1024);
    const events = [];
    let bytes = 0;
    let hasPrompt = false;
    // A single screenshot/tool result can span several pages. Reuse the
    // buffer until we have a prompt, re-reading the split line on each page.
    pages: for (let end = size; end > 0 && !hasPrompt && events.length < limit;) {
      const offset = Math.max(0, end - tail.length);
      const { bytesRead } = await file.read(tail, 0, end - offset, offset);
      const page = tail.subarray(0, bytesRead);
      const last = page.lastIndexOf(10);
      let stop = last;
      while (stop > 0 && events.length < limit) {
        const start = page.lastIndexOf(10, stop - 1);
        if (start < 0) break;
        const line = page.subarray(start + 1, stop);
        stop = start;
        if (!line.subarray(0, 150).includes('"event_msg"')) continue;
        const { type, payload } = JSON.parse(line);
        if (type !== 'event_msg') continue;
        if (payload.type === 'thread_rolled_back') break pages;
        if (payload.type !== 'item_completed' || payload.thread_id !== sessionId) continue;
        const item = payload.item;
        if (item?.type !== 'UserMessage' && item?.type !== 'AgentMessage') continue;
        const user = item.type === 'UserMessage';
        const text = item.content.filter(p => p.type === (user ? 'text' : 'Text')).map(p => p.text).join('');
        if (!text) continue;
        bytes += Buffer.byteLength(text);
        if (bytes > 1024 * 1024) break pages;
        if (user) hasPrompt = true;
        const common = { id: item.id, time: payload.completed_at_ms, anchor: item.id };
        events.push(user
          ? { ...common, type: 'user.message', source: 'user', text, blocks: [] }
          : { ...common, type: 'assistant.message', canonical: true, attemptId: item.id, blocks: [{ type: 'text', text }] });
      }
      end = offset + (stop >= 0 && stop < last ? stop + 1 : 0);
    }
    if (events.length) return { hasEarlier: true, events: events.reverse().map((event, i) => ({ ...event, seq: i + 1 })) };
  } finally {
    await file.close();
  }
}
