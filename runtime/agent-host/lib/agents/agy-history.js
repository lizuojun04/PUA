import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

function* fields(bytes) {
  let pos = 0;
  function number() {
    let value = 0;
    for (let factor = 1; pos < bytes.length && factor <= 2 ** 63; factor *= 128) {
      const byte = bytes[pos++];
      value += (byte & 127) * factor;
      if (byte < 128) return value;
    }
    throw Error('Invalid step metadata');
  }
  while (pos < bytes.length) {
    const tag = number();
    const wire = tag & 7;
    if (wire === 0) yield [tag >>> 3, number()];
    else if (wire === 2) {
      const length = number();
      if (pos + length > bytes.length) throw Error('Truncated step metadata');
      yield [tag >>> 3, bytes.subarray(pos, pos + length)];
      pos += length;
    } else if (wire === 1 || wire === 5) pos += wire === 1 ? 8 : 4;
    else throw Error('Unknown step metadata wire type');
  }
}

function stepTimes(bytes) {
  const times = {};
  for (const [field, value] of fields(bytes)) {
    if (![1, 7, 8].includes(field) || typeof value === 'number') continue;
    const stamp = Object.fromEntries(fields(value));
    if (Number.isSafeInteger(stamp[1])) times[field] = stamp[1] * 1000 + Math.floor((stamp[2] ?? 0) / 1e6);
  }
  return times;
}

// ACP can concatenate consecutive user inputs into a single replay turn.
// Only restore a different grouping if the original prompts match end to end.
function alignInputs(db, turns, events) {
  const inputs = db.prepare('SELECT step_payload FROM steps WHERE step_type = 14 ORDER BY idx').iterate();
  const prompts = events.filter(e => e.type === 'user.message' && e.source !== 'command-output');
  const aligned = [];
  let i = 0;
  for (const { text } of prompts) {
    const start = turns[i]?.start;
    let offset = 0;
    do {
      const payload = inputs.next().value?.step_payload;
      if (!payload || typeof text !== 'string') return [];
      const input = Object.fromEntries(fields(payload))[19];
      const part = Buffer.from(Object.fromEntries(fields(input))[2]).toString();
      if (!text.startsWith(part, offset)) return [];
      offset += part.length;
      i++;
    } while (offset < text.length);
    aligned.push({ start, end: turns[i - 1].end });
  }
  return i === turns.length ? aligned : [];
}

async function readTimes(file, count, events) {
  const { DatabaseSync } = await import('node:sqlite');
  const db = new DatabaseSync(file, { readOnly: true });
  try {
    const turns = [];
    for (const row of db.prepare('SELECT step_type, metadata FROM steps ORDER BY idx').iterate()) {
      const t = stepTimes(row.metadata);
      if (row.step_type === 14) turns.push({ start: t[1] });
      else if (turns.length) turns.at(-1).end = t[8] ?? t[7] ?? t[1];
    }
    return turns.length > count ? alignInputs(db, turns, events) : turns;
  } finally {
    db.close();
  }
}

export async function agyHistory(events, id, home = homedir()) {
  const starts = events.filter(e => e.type === 'turn.start');
  if (!starts.length) return events;
  const file = join(home, '.gemini', 'antigravity-cli', 'conversations', id + '.db');
  const times = /^[\da-f-]+$/i.test(id) && existsSync(file) ? await readTimes(file, starts.length, events).catch(() => []) : [];
  const turns = new Map(starts.map((e, i) => [e.turn, times.length === starts.length ? times[i] : undefined]));
  return events.map(event => {
    if (!turns.has(event.turn)) return event;
    const turn = turns.get(event.turn);
    if (event.images?.length && turn?.start) event = { ...event, imageTime: turn.start };
    if (event.type === 'turn.start' || event.type === 'user.message') return { ...event, time: turn?.start };
    if (event.type === 'turn.end') return { ...event, time: turn && turn.end >= turn.start ? turn.end : undefined };
    return event;
  });
}
