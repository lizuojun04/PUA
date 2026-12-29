import { deflateRaw, inflateRaw } from 'node:zlib';
import { promisify } from 'node:util';
import { setTimeout as wait } from 'node:timers/promises';
import { AgentError } from './errors.js';
import { compactHistory } from './session-history.js';

const pack = promisify(deflateRaw), unpack = promisify(inflateRaw);

function* pages(rows) {
  let end = rows.length, start = end, bytes = 0, turn = 0;
  for (let i = end - 1; i >= 0; i--) {
    turn += Buffer.byteLength(JSON.stringify(rows[i])) + 1;
    const boundary = rows[i].type === 'turn.start' && rows[i - 1]?.type !== 'goal.message';
    if (i && !boundary && rows[i].type !== 'goal.message') continue;
    if (bytes && bytes + turn > 3 * 1024 * 1024) {
      yield rows.slice(start, end);
      end = start;
      bytes = 0;
    }
    bytes += turn;
    start = i;
    turn = 0;
  }
  if (end) yield rows.slice(0, end);
}

export class HistoryPages {
  #pages = [];
  #loading;
  #seq = 0;
  #turn = 0;

  constructor(transcript, project, instance) {
    this.source = transcript;
    this.project = project;
    this.instance = instance;
  }

  async read(index) {
    if (index > this.#pages.length) throw new AgentError('bad-request', 'Unknown history cursor');
    if (index === this.#pages.length) {
      this.#loading ??= this.#next().finally(() => { this.#loading = undefined; });
      await this.#loading;
    }
    const page = this.#pages[index];
    if (!page) return { events: [] };
    const more = index + 1 < this.#pages.length || this.source.hasOlder();
    return { events: JSON.parse(await unpack(page.rows)), ...(more && { next: index + 1 }) };
  }

  async #next() {
    const until = Date.now() + 15000;
    while (this.source.hasOlder()) {
      const batch = await this.source.older();
      if (batch.length) {
        // Each replay page starts numbering from one. Keep the live feed's IDs stable.
        const events = [...await this.project(batch)];
        const turns = new Map();
        for (let i = events.length - 1; i >= 0; i--) {
          const e = events[i];
          if (e.turn != null && !turns.has(e.turn)) turns.set(e.turn, --this.#turn);
          events[i] = { ...e, seq: --this.#seq, ...(e.turn != null && { turn: turns.get(e.turn) }) };
        }
        const compact = compactHistory(events, this.instance);
        for (const page of pages(compact)) {
          const refs = new Set(page.filter(e => e.detailRef).map(e => e.callId));
          const details = refs.size && await pack(JSON.stringify(events.filter(e => refs.has(e.callId) && !e.parentCallId &&
            (e.type === 'tool.call' || e.type === 'tool.result'))));
          this.#pages.push({ rows: await pack(JSON.stringify(page)), refs, details });
        }
        return;
      }
      if (!this.source.hasOlder()) return;
      if (Date.now() >= until) throw new AgentError('history-pending', 'Older history is still loading. Scroll up to retry.');
      await wait(60);
    }
  }

  async detail(callId) {
    const page = this.#pages.find(p => p.refs.has(callId));
    if (page) return { events: JSON.parse(await unpack(page.details)).filter(e => e.callId === callId) };
    throw new AgentError('tool-detail-unavailable', 'Tool detail is no longer available');
  }
}
