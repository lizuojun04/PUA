import { randomBytes } from 'node:crypto';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mcpFailure } from './mcp-access.js';

const SHARED_SCRIPT = fileURLToPath(new URL('./shared-mcp.js', import.meta.url));
const MAX_BODY = 512 * 1024;

export class PeerServer {
  #server = createServer((req, res) => void this.#handle(req, res));
  #callers = new Map();
  #listening;
  #dir;

  constructor(dataRoot, folder = 'mcp') {
    this.#dir = join(dataRoot, folder);
  }

  async lend(access, backend, approve) {
    this.#listening ??= (async () => {
      await rm(this.#dir, { recursive: true, force: true });
      await mkdir(this.#dir, { recursive: true, mode: 0o700 });
      return new Promise((resolve, reject) => {
        this.#server.once('error', reject).listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${this.#server.address().port}/`));
      });
    })();
    const url = await this.#listening, token = randomBytes(24).toString('base64url'), caller = { lifetime: new AbortController() };
    const mcp = await access?.lend(backend, caller.lifetime.signal, approve);
    caller.mcp = mcp;
    const file = join(this.#dir, `${randomBytes(8).toString('hex')}.json`);
    await writeFile(file, JSON.stringify({ url, token }), { mode: 0o600, flag: 'wx' });
    this.#callers.set(token, caller);
    const spec = (name, lazy) => ({
      name, command: process.execPath, args: [SHARED_SCRIPT, file, name, ...(lazy ? ['--lazy'] : [])],
    });
    return {
      mcp,
      get servers() {
        return (mcp?.servers ?? []).filter(name => name !== 'peers').map(name => spec(name, mcp.deferred.has(name)));
      },
      specs: rows => rows.filter(r => r.name !== 'peers').map(r => spec(r.name, r.source !== 'builtin')),
      end: () => {
        this.#callers.delete(token);
        caller.lifetime.abort(new Error('the session ended'));
        void rm(file, { force: true }).catch(() => {});
      },
    };
  }

  async #handle(req, res) {
    const reply = (status, body) => res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body));
    const caller = this.#callers.get(req.headers.authorization?.slice('Bearer '.length));
    if (req.method !== 'POST' || !caller) return reply(404, { error: 'not found' });
    const abort = new AbortController();
    res.on('close', () => { if (!res.writableEnded) abort.abort(new Error('the call was given up')); });
    try {
      const chunks = [];
      let bytes = 0;
      for await (const chunk of req) {
        bytes += chunk.length;
        if (bytes > MAX_BODY) return reply(413, { error: 'the message is too long' });
        chunks.push(chunk);
      }
      const { mcp, method, params } = JSON.parse(Buffer.concat(chunks, bytes).toString('utf8'));
      const signal = AbortSignal.any([abort.signal, caller.lifetime.signal]);
      if (mcp && caller.mcp) {
        try { reply(200, await caller.mcp.request(mcp, method, params, signal)); }
        catch (error) {
          const code = mcpFailure(error);
          reply(code === 'mcp-denied' ? 403 : 502, { error: code });
        }
        return;
      }
      reply(404, { error: 'not found' });
    } catch (error) {
      if (!abort.signal.aborted) reply(400, { error: String(error?.message ?? error) });
    }
  }

  async close() {
    if (!this.#listening) return;
    await this.#listening.catch(() => {});
    await new Promise(resolve => { this.#server.close(resolve); this.#server.closeAllConnections(); });
  }
}
