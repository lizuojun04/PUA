import { EventEmitter } from 'node:events';
import { Duplex } from 'node:stream';

export const OPEN = 0, DATA = 1, END = 2, RESET = 3, CREDIT = 4, PING = 5, PONG = 6;
export const WINDOW = 256 * 1024;
const CHUNK = 16 * 1024;
const STREAMS = 256;
const HEADER = 5;

export class Messages {
  #buffer = Buffer.alloc(0);
  #queue = [];
  #handler;
  constructor(socket, { max = 65535, handler } = {}) {
    this.#handler = handler;
    this.max = max;
    socket.on('data', chunk => {
      this.#buffer = this.#buffer.length ? Buffer.concat([this.#buffer, chunk]) : chunk;
      try {
        for (;;) {
          if (this.#buffer.length < 2) return;
          const size = this.#buffer.readUInt16BE(0);
          if (size > this.max || size === 0) throw new Error('message size');
          if (this.#buffer.length < 2 + size) return;
          const message = this.#buffer.subarray(2, 2 + size);
          this.#buffer = this.#buffer.subarray(2 + size);
          this.#deliver(message);
        }
      } catch (failure) { socket.destroy(failure); }
    });
  }

  set handler(handler) {
    this.#handler = handler;
    while (this.#handler && this.#queue.length) this.#handler(this.#queue.shift());
  }

  #deliver(message) {
    if (this.#handler) this.#handler(message); else this.#queue.push(Buffer.from(message));
  }
}

export function frame(message) {
  const out = Buffer.allocUnsafe(2 + message.length);
  out.writeUInt16BE(message.length, 0);
  message.copy(out, 2);
  return out;
}

class Stream extends Duplex {
  #credit = WINDOW;
  #received = 0;
  #returned = 0;
  #waiting;
  #sentEnd = false;
  #gotEnd = false;
  #reset = false;

  constructor(wire, id, service) {
    super({ allowHalfOpen: true, readableHighWaterMark: CHUNK, writableHighWaterMark: CHUNK });
    Object.assign(this, { wire, id, service });
  }


  accept(data) {
    this.#received += data.length;
    if (this.#received - this.#returned > WINDOW) return this.destroy(new Error('credit exceeded'));
    this.push(data);
    process.nextTick(() => this.#give());
  }

  addCredit(more) {
    this.#credit += more;
    const wake = this.#waiting;
    this.#waiting = undefined;
    wake?.();
  }

  ended() { this.#gotEnd = true; this.push(null); }

  reset(reason) { this.#reset = true; this.resetReason = reason; this.destroy(); }


  _read() { process.nextTick(() => this.#give()); }

  #give() {
    if (this.destroyed) return;
    const owed = this.#received - this.#returned - this.readableLength;
    if (owed < WINDOW / 4 && !(owed > 0 && this.readableLength === 0)) return;
    this.#returned += owed;
    const body = Buffer.alloc(4);
    body.writeUInt32BE(owed);
    this.wire.send(CREDIT, this.id, body);
  }

  _write(chunk, _encoding, done) {
    this.#send(chunk).then(() => done(), done);
  }

  async #send(chunk) {
    for (let at = 0; at < chunk.length;) {
      while (this.#credit <= 0) {
        if (this.destroyed || this.#reset) throw new Error('closed');
        await new Promise((resolve, reject) => {
          const onClose = () => reject(new Error('closed'));
          this.once('close', onClose);
          this.#waiting = () => { this.off('close', onClose); resolve(); };
        });
        if (this.destroyed || this.#reset) throw new Error('closed');
      }
      const size = Math.min(CHUNK, this.#credit, chunk.length - at);
      this.#credit -= size;
      const room = this.wire.send(DATA, this.id, chunk.subarray(at, at + size));
      at += size;
      if (!room) {
        await this.wire.drained(this);
        if (this.destroyed || this.#reset) throw new Error('closed');
      }
    }
  }

  _final(done) {
    this.#sentEnd = true;
    this.wire.send(END, this.id);
    done();
  }

  _destroy(failure, done) {
    if (!this.#reset && !(this.#sentEnd && this.#gotEnd)) this.wire.send(RESET, this.id, Buffer.from(failure?.message ?? 'closed'));
    this.wire.forget(this);
    this.#waiting = undefined;
    done(failure);
  }
}

export class Wire extends EventEmitter {
  #streams = new Map();
  #next;
  #lastHeard = Date.now();
  #pinged = false;
  #drain = new Map();
  #messages;
  #running = false;
  #timer;
  closed = false;

  constructor({ socket, session, initiator, messages, pingMs = 20_000, autostart = true }) {
    super();
    Object.assign(this, { socket, session, initiator });
    this.#messages = messages;
    this.#next = initiator ? 1 : 2;
    if (autostart) setImmediate(() => this.run());
    socket.on('drain', () => { for (const { resolve } of this.#drain.values()) resolve(); this.#drain.clear(); });
    socket.once('close', () => this.close('connection closed'));
    socket.on('error', () => {});
    this.#timer = setInterval(() => this.#tick(pingMs), Math.max(10, pingMs / 4));
    this.#timer.unref();
  }

  get streams() { return this.#streams.size; }

  run(first) {
    if (this.#running || this.closed) return;
    this.#running = true;
    if (first) this.#handle(first);
    this.#messages.handler = message => this.#receive(message);
  }

  send(type, id, content = Buffer.alloc(0)) {
    if (this.closed) return true;
    const message = Buffer.allocUnsafe(HEADER + content.length);
    message.writeUInt8(type, 0);
    message.writeUInt32BE(id, 1);
    content.copy(message, HEADER);
    return this.socket.write(frame(this.session.encrypt(message)));
  }

  drained(stream) {
    return new Promise((resolve, reject) => {
      if (this.closed || stream.destroyed) return reject(new Error('closed'));
      this.#drain.set(stream, { resolve, reject });
    });
  }

  open(service) {
    const id = this.#next;
    this.#next += 2;
    const stream = this.#add(id, service);
    this.send(OPEN, id, Buffer.from(JSON.stringify({ service })));
    return stream;
  }

  forget(stream) {
    if (this.#streams.get(stream.id) === stream) this.#streams.delete(stream.id);
    this.#drain.get(stream)?.reject(new Error('closed'));
    this.#drain.delete(stream);
  }

  close(reason = 'closed') {
    if (this.closed) return;
    this.closed = true;
    clearInterval(this.#timer);
    for (const stream of [...this.#streams.values()]) stream.reset(reason);
    for (const { reject } of this.#drain.values()) reject(new Error('closed'));
    this.#drain.clear();
    this.socket.destroy();
    this.emit('close', reason);
  }

  #add(id, service) {
    const stream = new Stream(this, id, service);
    stream.on('error', () => {});
    this.#streams.set(id, stream);
    return stream;
  }

  #tick(pingMs) {
    const quiet = Date.now() - this.#lastHeard;
    if (quiet < pingMs) return;
    if (this.#pinged && quiet >= 2 * pingMs) return this.close('no answer');
    if (!this.#pinged) { this.#pinged = true; this.send(PING, 0); }
  }

  #receive(sealed) {
    let message;
    try { message = this.session.decrypt(sealed); } catch { return this.close('bad message'); }
    this.#handle(message);
  }

  #handle(message) {
    if (message.length < HEADER) return this.close('bad message');
    this.#lastHeard = Date.now();
    this.#pinged = false;
    const type = message[0], id = message.readUInt32BE(1), content = message.subarray(HEADER);
    if (type === PING) return void this.send(PONG, 0);
    if (type === PONG) return;
    const stream = this.#streams.get(id);
    if (type === OPEN) return this.#opened(id, stream, content);
    if (!stream) return;
    if (type === DATA) stream.accept(Buffer.from(content));
    else if (type === END) stream.ended();
    else if (type === RESET) stream.reset(content.toString());
    else if (type === CREDIT && content.length === 4) stream.addCredit(content.readUInt32BE(0));
  }

  #opened(id, held, content) {
    let service;
    try { service = JSON.parse(content).service; } catch {  }
    if (held || typeof service !== 'string' || id % 2 === (this.initiator ? 1 : 0) || id === 0 || this.#streams.size >= STREAMS) {
      return void this.send(RESET, id, Buffer.from('refused'));
    }
    this.emit('stream', this.#add(id, service));
  }
}
