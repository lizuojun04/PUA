// Lends every session a small stdio MCP server (peers-mcp.js) with the tools for
// talking to the other agents. The server forwards each call to a loopback endpoint
// here; its token says which session is calling, so no agent can speak for another. The
// token goes by a private file: older Claude Code takes servers on its command line,
// which everybody on the machine can read.
import { randomBytes } from 'node:crypto';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mcpFailure } from './mcp-access.js';
import { PeerError } from './peers.js';

const MCP_SCRIPT = fileURLToPath(new URL('./peers-mcp.js', import.meta.url));
const SHARED_SCRIPT = fileURLToPath(new URL('./shared-mcp.js', import.meta.url));
const MAX_BODY = 512 * 1024;

export class PeerServer {
  #peers;
  #server = createServer((req, res) => void this.#handle(req, res));
  #callers = new Map(); // token -> { key, lifetime }, the key once its session is open
  #listening;
  #dir;

  constructor(peers, dataRoot, folder = 'peers') {
    this.#peers = peers;
    this.#dir = join(dataRoot, folder);
  }

  /** The server for a session about to open; `bind` names the session, `end` takes it back. */
  async lend(access, backend) {
    this.#listening ??= (async () => {
      // What an earlier run left behind opens nothing any more.
      await rm(this.#dir, { recursive: true, force: true });
      await mkdir(this.#dir, { recursive: true, mode: 0o700 });
      return new Promise((resolve, reject) => {
        this.#server.once('error', reject).listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${this.#server.address().port}/`));
      });
    })();
    const url = await this.#listening, token = randomBytes(24).toString('base64url'), caller = { lifetime: new AbortController() };
    const mcp = await access?.lend(backend, caller.lifetime.signal);
    caller.mcp = mcp;
    caller.restrict = access?.restrictPeers;
    const peers = !caller.restrict || await mcp.permits('peers');
    const file = join(this.#dir, `${randomBytes(8).toString('hex')}.json`);
    await writeFile(file, JSON.stringify({ url, token }), { mode: 0o600, flag: 'wx' });
    this.#callers.set(token, caller);
    return {
      server: peers && { name: 'peers', command: process.execPath, args: [MCP_SCRIPT, file], trusted: !caller.restrict },
      servers: (mcp?.servers ?? []).filter(name => name !== 'peers').map(name => {
        const args = [SHARED_SCRIPT, file, name];
        if (mcp.deferred?.has(name)) args.push('--lazy');
        return { name, command: process.execPath, args };
      }),
      canDelegate: () => !caller.restrict || mcp.permits('peers'),
      bind: key => { caller.key = key; },
      end: () => {
        this.#callers.delete(token);
        caller.lifetime.abort(new PeerError('the session ended'));
        void rm(file, { force: true }).catch(() => {});
      },
    };
  }

  async #handle(req, res) {
    const reply = (status, body) => res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body));
    const caller = this.#callers.get(req.headers.authorization?.slice('Bearer '.length));
    if (req.method !== 'POST' || !caller) return reply(404, { error: 'not found' });
    const abort = new AbortController();
    res.on('close', () => { if (!res.writableEnded) abort.abort(new PeerError('the call was given up')); });
    try {
      const chunks = [];
      let bytes = 0;
      for await (const chunk of req) {
        bytes += chunk.length;
        if (bytes > MAX_BODY) return reply(413, { error: 'the message is too long' });
        chunks.push(chunk);
      }
      const { tool, args, mcp, method, params } = JSON.parse(Buffer.concat(chunks, bytes).toString('utf8'));
      const signal = AbortSignal.any([abort.signal, caller.lifetime.signal]);
      if (mcp && caller.mcp) {
        try { reply(200, await caller.mcp.request(mcp, method, params, signal)); }
        catch (error) {
          const code = mcpFailure(error);
          reply(code === 'mcp-denied' ? 403 : 502, { error: code });
        }
        return;
      }
      if (!caller.key) return reply(404, { error: 'not found' });
      if (caller.restrict && !await caller.mcp.permits('peers')) return reply(403, { error: 'delegation denied' });
      reply(200, { text: await this.#peers.call(caller.key, tool, args, signal) });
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
