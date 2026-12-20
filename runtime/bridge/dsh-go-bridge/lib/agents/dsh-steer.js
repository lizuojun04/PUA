// ACP admits one prompt at a time. The local DSH profile can also deliver
// text to the running agent's own inbox without cancelling its tools.
import { createHash, randomUUID } from 'node:crypto';
import { createServer, createConnection } from 'node:net';
import { join } from 'node:path';
import { unlinkSync } from 'node:fs';
import { sessionEvent } from './dsh-events.js';

const endpoint = (dir, id) => join(dir, createHash('sha256').update(id).digest('hex').slice(0, 32));

export const name = 'pua-steer';
export const inject = ['agents'];

export function apply(ctx, { dir }) {
  const servers = new Map();
  ctx.on('agent/created', ({ agent }) => {
    const path = endpoint(dir, agent.session.id);
    const server = createServer({ allowHalfOpen: true }, socket => {
      let text = '';
      socket.on('error', () => socket.destroy());
      socket.setEncoding('utf8').on('data', part => { text += part; });
      socket.on('end', () => {
        if (text === '?') {
          // DSH implements session/resume without ACP's session/load replay.
          const events = [];
          for (const event of agent.session.snapshotEvents()) {
            const row = sessionEvent(event);
            if (row) events.push(row);
          }
          return socket.end(JSON.stringify(events));
        }
        if (!text.startsWith('+')) return socket.end('refused');
        if (agent.status === 'idle' || !servers.has(agent)) return socket.end('idle');
        try {
          agent.steer({ id: randomUUID(), role: 'user', source: { kind: 'user' }, content: [{ type: 'text', text: text.slice(1) }] });
          socket.end('ok');
        } catch {
          socket.end('refused');
        }
      });
    });
    // A crashed CLI may leave its socket in this Hub's private directory.
    try { unlinkSync(path); } catch (error) { if (error.code !== 'ENOENT') throw error; }
    servers.set(agent, server);
    server.listen(path).unref();
  });
  ctx.on('agent/disposed', ({ agent }) => {
    servers.get(agent)?.close();
    servers.delete(agent);
  });
  ctx.on('dispose', () => {
    for (const server of servers.values()) server.close();
    servers.clear();
  });
}

export const steerDsh = (dir, id, text) => request(dir, id, '+' + text);

export async function dshReplay(dir, id) {
  const events = JSON.parse(await request(dir, id, '?'));
  // ACP numbers a resumed run from one. Keep its new rows distinct from
  // restored native turns, including when the session is attached again.
  let turn = 0, seq = 0;
  for (const e of events) {
    if (e.turn > turn) turn = e.turn;
    if (e.seq > seq) seq = e.seq;
  }
  if (events.findLast(e => e.type === 'turn.start' || e.type === 'turn.end')?.type === 'turn.start') {
    events.push({ type: 'turn.end', turn, reason: { kind: 'interrupted' }, time: events.at(-1).time });
  }
  return { events, append: batch => batch.map(e => ({ ...e,
    ...(typeof e.turn === 'number' && { turn: e.turn + turn }),
    ...(typeof e.seq === 'number' && { seq: e.seq + seq }),
  })) };
}

function request(dir, id, text) {
  return new Promise((resolve, reject) => {
    const socket = createConnection(endpoint(dir, id), () => socket.end(text));
    let reply = '';
    socket.setTimeout(3000, () => socket.destroy(new Error('DSH inbox timed out')));
    socket.setEncoding('utf8').on('data', part => { reply += part; });
    socket.on('error', reject);
    socket.on('end', () => reply ? resolve(reply) : reject(new Error('DSH inbox closed')));
  });
}
