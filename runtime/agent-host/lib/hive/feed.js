import { randomBytes } from 'node:crypto';

export const newId = () => randomBytes(6).toString('base64url');
const sizes = new WeakMap();
export function sizeOf(entry) {
  let size = sizes.get(entry);
  if (size === undefined) {
    size = JSON.stringify(entry).length;
    sizes.set(entry, size);
  }
  return size;
}

export class Feed {
  constructor({ epoch = newId(), maxEntries = Infinity } = {}) {
    Object.assign(this, { epoch, maxEntries, head: 0, floor: 0, floorMark: undefined });
    this.entries = new Map();
    this.keys = new Map();
    this.readers = new Set();
  }

  append(body, notes) {
    const entry = [this.head + 1, body];
    if (notes) entry.push(notes);
    this.accept([entry]);
    return entry[0];
  }

  accept(entries) {
    for (const entry of entries) {
      const [pos, , { k: key, x: clear } = {}] = entry;
      if (pos <= this.head) continue;
      if (clear !== undefined) {
        const old = this.keys.get(clear);
        if (typeof old === 'number') this.entries.delete(old);
        else if (old) for (const held of old) this.entries.delete(held);
        this.keys.delete(clear);
      }
      if (key !== undefined) {
        // A replaceable progress update normally has just one position. Only deltas need a set.
        const held = this.keys.get(key);
        if (held === undefined) this.keys.set(key, pos);
        else if (typeof held === 'number') this.keys.set(key, new Set([held, pos]));
        else held.add(pos);
      }
      this.entries.set(pos, entry);
      this.head = pos;
    }
    while (this.entries.size > this.maxEntries) {
      // Recreating an iterator on every eviction repeatedly scans deleted Map slots.
      const next = this.floor + 1;
      const oldest = this.entries.has(next) ? next : this.entries.keys().next().value;
      const entry = this.entries.get(oldest);
      this.floorMark = entry[2]?.b ?? this.floorMark;
      this.floor = oldest;
      this.drop(oldest, entry);
    }
    for (const reader of this.readers) reader();
  }

  drop(pos, entry) {
    this.entries.delete(pos);
    // An attempt may never send its terminal event. Bound the index by the replay window too.
    const key = entry[2]?.k;
    if (key === undefined) return;
    const positions = this.keys.get(key);
    if (typeof positions === 'number') this.keys.delete(key);
    else {
      positions.delete(pos);
      if (!positions.size) this.keys.delete(key);
    }
  }

  trim(pos) {
    this.floorMark = this.markAt(pos) ?? this.floorMark;
    // Acknowledging a short prefix of a large relay backlog must not rescan deleted slots.
    if (pos - this.floor < this.entries.size) {
      for (let held = this.floor + 1; held <= pos; held++) {
        const entry = this.entries.get(held);
        if (entry) this.drop(held, entry);
      }
    } else {
      for (const [held, entry] of this.entries) {
        if (held > pos) break;
        this.drop(held, entry);
      }
    }
    this.floor = Math.max(this.floor, pos);
  }

  markAt(pos) {
    const end = Math.min(pos, this.head);
    if (end <= this.floor) return this.floorMark;
    const exact = this.entries.get(end);
    if (exact) return exact[2]?.b;
    // Replaced progress events leave gaps of arbitrary length, especially on relays.
    let mark = this.floorMark;
    for (const [p, entry] of this.entries) {
      if (p > end) break;
      mark = entry[2]?.b;
    }
    return mark;
  }

  agrees({ epoch, after = 0, mark }) {
    return epoch === this.epoch && (after === 0 || mark === undefined || (after <= this.head && this.markAt(after) === mark));
  }

  restart(epoch, floor = 0) {
    Object.assign(this, { epoch, floor, head: floor, floorMark: undefined });
    this.entries.clear();
    this.keys.clear();
  }

  after(pos, maxBytes = Infinity) {
    const out = [];
    let bytes = 0;
    const add = entry => { out.push(entry); return maxBytes === Infinity || (bytes += sizeOf(entry)) < maxBytes; };
    if (this.head - pos < this.entries.size) {
      for (let p = pos + 1; p <= this.head; p++) if (this.entries.has(p) && !add(this.entries.get(p))) break;
    } else {
      for (const [p, entry] of this.entries) if (p > pos && !add(entry)) break;
    }
    return out;
  }
}
