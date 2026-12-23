import { Feed, newId, sizeOf } from './feed.js';

const CHUNK = 16 * 1024, DELAY = 150, LEAST = 2 * 1024, MOST = 1024 * 1024, MESSAGES = 64 * 1024;
const FORGET = 10 * 60_000;
const split = feed => { const i = feed.indexOf('/'); return [feed.slice(0, i), feed.slice(i + 1)]; };

export class Node {
  constructor(id, { journal = [], may = () => true, onMessage = () => {}, onNodes = () => {}, onRival = () => {}, clock = Date.now, now = () => performance.now(), mint = newId } = {}) {
    Object.assign(this, { id, journal, may, onMessage, onNodes, onRival, clock, now, mint, boot: mint() });
    this.feeds = new Map();
    this.copies = new Map();
    this.links = new Map();
    this.cards = new Map();
    this.subscriptions = new Set();
    this.taken = new Map();
    this.#recover();
    this.#introduce();
  }

  feed(name, options) {
    return this.feeds.get(name) ?? this.feeds.set(name, new Feed({ ...options, epoch: options?.epoch ?? this.mint() })).get(name);
  }


  append(name, body, notes) {
    const feed = this.feed(name), marked = { ...notes, b: this.boot };
    this.#write({ feed: name, epoch: feed.epoch, body, notes: marked });
    return feed.append(body, marked);
  }

  #write(row) {
    if (this.writing) this.writing.push(row); else this.journal.push([row]);
  }

  atOnce(run) {
    if (this.writing) return run();
    this.writing = [];
    try { run(); if (this.writing.length) this.journal.push(this.writing); } finally { this.writing = undefined; }
  }

  #recover() {
    const open = new Map();
    for (const { feed, trim, renew, from, act, epoch, pos, body, notes } of this.journal.flat()) {
      if (feed !== undefined) this.feed(feed, { epoch }).append(body, notes);
      else if (trim !== undefined) this.feeds.get(trim).trim(pos);
      else if (renew !== undefined) this.feeds.get(renew).epoch = epoch;
      else if (from !== undefined) { this.#taken(from, epoch, pos, notes.b); open.set(`${from}/${notes.b}/${pos}`, [from, pos, body, notes]); }
      else open.delete(`${act}/${notes.b}/${pos}`);
    }
    for (const message of open.values()) this.#act(...message);
  }


  send(to, body) {
    return this.append(`to/${to}`, body);
  }

  listen(from) {
    return this.subscribe(`${from}/to/${this.id}`, this.taken.get(from), (entries, { epoch }) => {
      for (const [pos, body, notes] of entries) {
        if (pos <= (this.taken.get(from)?.runs.get(notes.b) ?? 0)) continue;
        this.#taken(from, epoch, pos, notes.b);
        this.#write({ from, epoch, pos, body, notes });
        this.#act(from, pos, body, notes);
      }
    });
  }

  #taken(from, epoch, pos, mark) {
    const runs = this.taken.get(from)?.runs ?? new Map();
    this.taken.set(from, { epoch, after: pos, mark, runs: runs.set(mark, pos) });
  }

  #act(from, pos, body, notes) {
    this.atOnce(() => {
      const effect = this.onMessage(from, body, this);
      this.#write({ act: from, pos, notes, effect });
    });
  }


  #introduce(minSeq = 0) {
    const seq = Math.max(this.clock(), (this.cards.get(this.id)?.seq ?? 0) + 1, minSeq + 1);
    this.#learn([this.id, seq, [...this.links.keys()], this.boot]);
  }

  #learn([id, seq, links, boot], from) {
    if (this.retired) return;
    const current = this.cards.get(id);
    if (id === this.id && from && boot !== this.boot && seq >= (current?.seq ?? -1)) {
      if (this.rival === boot) return this.#retire();
      this.rival = boot;
      return this.#introduce(seq);
    }
    if (seq <= (current?.seq ?? -1) || (id === this.id && from)) return;
    this.cards.set(id, { seq, links, boot });
    this.#forget();
    for (const link of this.links.values()) if (link !== from) link.post(['node', id, seq, links, boot]);
    this.#reroute();
    this.onNodes(this.cards);
  }

  #forget() {
    for (const [id, card] of this.cards) {
      if (this.reaches(id)) card.lost = undefined;
      else if (this.now() - (card.lost ??= this.now()) > FORGET) this.cards.delete(id);
    }
  }

  #retire() {
    this.retired = true;
    for (const link of this.links.values()) link.down();
    this.onRival();
  }

  #next(owner) {
    if (this.links.has(owner)) return this.links.get(owner);
    const seen = new Set([owner]);
    for (let ring = [owner]; ring.length;) {
      const outer = [];
      for (const id of ring) for (const peer of this.cards.get(id)?.links ?? []) {
        if (seen.has(peer) || !this.cards.get(peer)?.links.includes(id)) continue;
        if (peer === this.id) return this.links.get(id);
        seen.add(peer);
        outer.push(peer);
      }
      ring = outer;
    }
    return undefined;
  }

  reaches(id) {
    return id === this.id || this.#next(id) !== undefined;
  }

  #reroute() {
    for (const sub of this.subscriptions) {
      const next = this.#next(split(sub.feed)[0]);
      if (next === sub.link) continue;
      this.#leave(sub);
      if (next) this.#open(sub, next);
    }
  }


  subscribe(feed, { epoch, after = 0, mark, done = after } = {}, onEntries, { relay = false, onGone } = {}) {
    const sub = { feed, epoch, after, mark, done, onEntries, onGone, relay, link: undefined, ch: undefined };
    this.subscriptions.add(sub);
    const next = this.#next(split(feed)[0]);
    if (next) this.#open(sub, next);
    return Object.assign(sub, { close: () => { this.subscriptions.delete(sub); this.#leave(sub); } });
  }

  #open(sub, link) {
    sub.link = link;
    sub.ch = ++link.lastCh;
    link.reading.set(sub.ch, sub);
    const { epoch, after, mark, done } = sub;
    link.post(['open', sub.ch, sub.feed, epoch === undefined ? {} : { epoch, after, mark, done }]);
  }

  #leave(sub) {
    if (!sub.link) return;
    sub.link.reading.delete(sub.ch);
    sub.link.post(['close', sub.ch]);
    sub.link = undefined;
  }


  link(peer, write) {
    this.links.get(peer)?.down();
    const link = { peer, lastCh: 0, reading: new Map(), serving: new Map(), up: !this.retired, turns: 0, flight: 0, budget: CHUNK, quickest: Infinity };
    link.post = frame => { if (link.up) write(frame); };
    link.receive = frame => { if (link.up) this.#receive(link, frame); };
    link.down = () => {
      if (!link.up) return;
      link.up = false;
      if (this.links.get(peer) === link) this.links.delete(peer);
      for (const reader of link.serving.values()) this.#stopServing(reader);
      this.#introduce();
    };
    if (this.retired) return link;
    this.links.set(peer, link);
    for (const [id, { seq, links, boot }] of this.cards) if (id !== this.id) link.post(['node', id, seq, links, boot]);
    this.#introduce();
    return link;
  }

  #receive(link, [type, ...rest]) {
    if (type === 'node') return this.#learn(rest, link);
    const [ch, ...args] = rest;
    if (type === 'open') return this.#serve(link, ch, ...args);
    if (type === 'data') return this.#take(link, ch, ...args);
    const reader = link.serving.get(ch);
    if (!reader) return;
    if (type === 'close') { link.serving.delete(ch); this.#stopServing(reader); return this.#pump(link); }
    if (type !== 'ack') return;
    const [epoch, done] = args;
    if (reader.over || epoch !== reader.epoch) return;
    while (reader.inflight[0]?.[0] <= done) this.#landed(link, reader, reader.inflight.shift());
    reader.onDone?.(done);
    this.#pump(link);
  }

  #landed(link, reader, [, bytes, sent]) {
    reader.flight -= bytes;
    if (reader.rank === 0) return;
    const full = link.flight > link.budget / 2, took = this.now() - sent;
    link.flight -= bytes;
    link.quickest = Math.min(link.quickest, took);
    if (took > link.quickest + DELAY) link.budget = Math.max(LEAST, link.budget * 0.8);
    else if (full) link.budget = Math.min(MOST, link.budget + bytes);
  }

  #take(link, ch, entries, first = {}) {
    const sub = link.reading.get(ch), over = first.epoch !== undefined && first;
    if (!sub) return;
    if (entries === null) {
      link.reading.delete(ch);
      this.subscriptions.delete(sub);
      sub.link = undefined;
      return sub.onGone?.();
    }
    if (over) Object.assign(sub, { epoch: over.epoch, after: over.floor, mark: undefined, done: 0 });
    if (entries.length) [sub.after, , { b: sub.mark } = {}] = entries.at(-1);
    sub.onEntries(entries, { ...first, reset: Boolean(over), epoch: sub.epoch });
    if (entries.length && !sub.relay) this.#done(sub, sub.after);
  }

  #done(sub, pos) {
    if (pos <= sub.done) return;
    sub.done = pos;
    sub.link?.post(['ack', sub.ch, sub.epoch, pos]);
  }


  #serve(link, ch, name, from = {}) {
    const [owner, own] = split(name), mine = owner === this.id, addressed = own.startsWith('to/');
    if (!this.may(link.peer, name) || (mine && !addressed && !this.feeds.has(own))) return link.post(['data', ch, null]);
    const copy = mine ? undefined : this.#copy(name, from);
    const feed = copy?.feed ?? this.feed(own);
    const agrees = feed.agrees(from);
    if (mine && !agrees && from.epoch === feed.epoch) {
      feed.epoch = this.mint();
      this.#write({ renew: own, epoch: feed.epoch });
    }
    const reader = { link, ch, feed, copy, epoch: from.epoch, pos: from.after ?? 0, done: 0, first: true, over: !agrees, inflight: [], flight: 0, turn: 0, rank: addressed ? 0 : own.startsWith('b/') ? 2 : 1 };
    if (addressed) reader.onDone = pos => {
      if (copy) {
        reader.done = Math.max(reader.done, pos);
        return this.#ackCopy(copy);
      }
      if (pos <= feed.floor) return;
      this.#write({ trim: own, pos });
      feed.trim(pos);
    };
    reader.wake = () => this.#pump(link);
    feed.readers.add(reader.wake);
    copy?.readers.add(reader);
    link.serving.set(ch, reader);
    if (addressed && agrees) reader.onDone(from.done ?? from.after ?? 0);
    this.#pump(link);
  }

  #copy(name, from) {
    const relay = split(name)[1].startsWith('to/'), held = this.copies.get(name);
    if (held) {
      const { feed, sub } = held, need = feed.agrees(from) ? from.after : 0;
      if (need >= feed.floor) return held;
      const { link } = sub;
      feed.restart(feed.epoch, need);
      feed.floorMark = need ? from.mark : undefined;
      this.#leave(sub);
      Object.assign(sub, { after: need, mark: feed.floorMark });
      if (link) this.#open(sub, link);
      return held;
    }
    const feed = new Feed({ epoch: from.epoch ?? '' }), copy = { name, feed, readers: new Set(), head: undefined };
    feed.restart(feed.epoch, from.after);
    feed.floorMark = from.mark;
    this.copies.set(name, copy);
    copy.sub = this.subscribe(name, from, (entries, { reset, epoch, floor, head }) => {
      copy.head = head ?? copy.head;
      if (reset) {
        feed.restart(epoch, floor);
        for (const reader of copy.readers) Object.assign(reader, { done: 0, over: true });
      }
      feed.accept(entries);
    }, { relay, onGone: () => {
      for (const reader of copy.readers) { reader.link.serving.delete(reader.ch); reader.link.post(['data', reader.ch, null]); this.#stopServing(reader); }
    } });
    return copy;
  }

  #ackCopy(copy) {
    let through = copy.feed.head;
    for (const reader of copy.readers) {
      if (reader.over) return;
      through = Math.min(through, reader.done);
    }
    this.#done(copy.sub, through);
    if (through > copy.feed.floor) copy.feed.trim(through);
  }

  #stopServing({ feed, copy, wake, ...reader }) {
    feed.readers.delete(wake);
    if (feed.readers.size === 0) feed.onLeft?.();
    if (reader.rank) reader.link.flight -= reader.flight;
    if (!copy) return;
    for (const held of copy.readers) if (held.link === reader.link && held.ch === reader.ch) copy.readers.delete(held);
    if (copy.readers.size > 0) {
      if (copy.sub.relay) this.#ackCopy(copy);
      return;
    }
    copy.sub.close();
    this.copies.delete(copy.name);
  }

  #pump(link) {
    if (link.pumping) return;
    link.pumping = true;
    queueMicrotask(() => {
      link.pumping = false;
      for (const rank of [0, 1, 2]) {
        for (let more = true; more;) {
          const waiting = [...link.serving.values()].filter(reader => reader.rank === rank).sort((a, b) => a.turn - b.turn || a.ch - b.ch);
          more = false;
          for (const reader of waiting) if (this.#step(link, reader)) { more = true; reader.turn = ++link.turns; }
        }
      }
    });
  }

  #step(link, reader) {
    const { feed, copy, first } = reader;
    if (!link.up || (copy && copy.head === undefined)) return false;
    const over = reader.over || reader.epoch !== feed.epoch || reader.pos < feed.floor;
    if (!over && !first && reader.pos >= feed.head) return false;
    if (over) {
      if (reader.rank) link.flight -= reader.flight;
      Object.assign(reader, { epoch: feed.epoch, pos: feed.floor, done: feed.floor, over: false, flight: 0, inflight: [] });
    }
    const room = reader.rank === 0 ? MESSAGES - reader.flight : link.budget - link.flight;
    const entries = room > 0 ? feed.after(reader.pos, Math.min(CHUNK, room)) : [];
    if (entries.length) {
      const bytes = entries.reduce((sum, entry) => sum + sizeOf(entry), 0);
      reader.pos = entries.at(-1)[0];
      reader.flight += bytes;
      if (reader.rank) link.flight += bytes;
      reader.inflight.push([reader.pos, bytes, this.now()]);
    } else if (!over && !first) {
      if (room > 0) reader.pos = feed.head;
      return false;
    }
    reader.first = false;
    link.post(['data', reader.ch, entries, ...(over || first ? [{ head: Math.max(feed.head, copy?.head ?? 0), ...(over && { epoch: feed.epoch, floor: feed.floor }) }] : [])]);
    return true;
  }
}
