import { randomBytes } from 'node:crypto';

export const newId = () => randomBytes(6).toString('base64url');
const sizes = new WeakMap();
export function sizeOf(entry) {
  if (!sizes.has(entry)) sizes.set(entry, JSON.stringify(entry).length);
  return sizes.get(entry);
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
      if (clear !== undefined) { for (const old of this.keys.get(clear) ?? []) this.entries.delete(old); this.keys.delete(clear); }
      if (key !== undefined) (this.keys.get(key) ?? this.keys.set(key, []).get(key)).push(pos);
      this.entries.set(pos, entry);
      this.head = pos;
    }
    while (this.entries.size > this.maxEntries) this.trim(this.entries.keys().next().value);
    for (const reader of this.readers) reader();
  }

  trim(pos) {
    this.floorMark = this.markAt(pos) ?? this.floorMark;
    for (const held of this.entries.keys()) { if (held > pos) break; this.entries.delete(held); }
    this.floor = Math.max(this.floor, pos);
  }

  markAt(pos) {
    for (let p = Math.min(pos, this.head); p > this.floor; p--) if (this.entries.has(p)) return this.entries.get(p)[2]?.b;
    return this.floorMark;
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
    const add = entry => { out.push(entry); bytes += sizeOf(entry); return bytes < maxBytes; };
    if (this.head - pos < this.entries.size) {
      for (let p = pos + 1; p <= this.head; p++) if (this.entries.has(p) && !add(this.entries.get(p))) break;
    } else {
      for (const [p, entry] of this.entries) if (p > pos && !add(entry)) break;
    }
    return out;
  }
}
