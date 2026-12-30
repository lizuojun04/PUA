import { randomUUID } from 'node:crypto';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { readFile, writeFile } from 'node:fs/promises';
import { isAbsolute } from 'node:path';
import { StringDecoder } from 'node:string_decoder';

const methods = new Set(['fs/read_text_file', 'fs/write_text_file', 'terminal/create', 'terminal/output',
  'terminal/wait_for_exit', 'terminal/kill', 'terminal/release']);

function capture(child, limit) {
  const chunks = [];
  let bytes = 0, truncated = false;
  function append(value) {
    if (!value) return;
    const chunk = Buffer.from(value);
    chunks.push(chunk);
    bytes += chunk.length;
    if (bytes <= limit) return;
    truncated = true;
    while (chunks.length && bytes - chunks[0].length >= limit) bytes -= chunks.shift().length;
    if (bytes > limit) {
      const head = chunks[0];
      let offset = bytes - limit;
      while ((head[offset] & 0xc0) === 0x80) offset++;
      chunks[0] = head.subarray(offset);
      bytes -= offset;
    }
  }
  for (const stream of [child.stdout, child.stderr]) {
    const decoder = new StringDecoder();
    stream.on('data', data => append(decoder.write(data)));
    stream.on('end', () => append(decoder.end()));
  }
  return () => ({ output: Buffer.concat(chunks, bytes).toString(), truncated });
}

function terminate(child, signal) {
  try { process.kill(-child.pid, signal); }
  catch (error) { if (error.code !== 'ESRCH') throw error; }
}

async function launch(params, cwd, signal, emit) {
  const { command, args = [], env = [], outputByteLimit } = params;
  const child = spawn(command, args, {
    cwd, detached: true, stdio: ['ignore','pipe','pipe'],
    env: { ...process.env, ...Object.fromEntries(env.map(e => [e.name, e.value])) },
  });
  const output = capture(child, outputByteLimit ?? 1024 * 1024);
  const terminalId = randomUUID();
  const taskId = 'terminal:' + terminalId;
  let exitStatus;
  const closed = new Promise(resolve => child.once('close', (exitCode, signal) => {
    exitStatus = { exitCode, signal };
    resolve(exitStatus);
  }));
  await once(child, 'spawn');
  emit([{ type: 'task.start', taskId, description: command, background: true }]);
  closed.then(({ exitCode, signal }) => emit([{ type: 'task.end', taskId,
    status: signal ? 'stopped' : exitCode === 0 ? 'completed' : 'failed' }]));
  async function kill() {
    if (!exitStatus) {
      terminate(child, 'SIGTERM');
      const timer = setTimeout(() => terminate(child, 'SIGKILL'), 2000).unref();
      await closed;
      clearTimeout(timer);
    }
    return {};
  }
  if (signal?.aborted) { await kill(); signal.throwIfAborted(); }
  return { terminalId, sessionId: params.sessionId, kill,
    output: () => ({ ...output(), ...(exitStatus && { exitStatus }) }),
    async wait(signal) {
      if (!signal) return closed;
      signal.throwIfAborted();
      return new Promise((resolve, reject) => {
        const cancel = () => reject(signal.reason);
        signal.addEventListener('abort', cancel, { once: true });
        closed.then(result => { signal.removeEventListener('abort', cancel); resolve(result); });
      });
    },
  };
}

export function acpDelegates({ cwd, emit, authorize }) {
  const terminals = new Map();
  const lifetime = new AbortController();
  return {
    handles: method => methods.has(method),
    capabilities: { fs: { readTextFile: true, writeTextFile: true }, terminal: true },
    async run(method, params, requestSignal) {
      const signal = requestSignal ? AbortSignal.any([requestSignal, lifetime.signal]) : lifetime.signal;
      signal.throwIfAborted();
      const { sessionId, terminalId, path } = params;
      if (method.startsWith('terminal/') && method !== 'terminal/create') {
        const terminal = terminals.get(terminalId);
        if (!terminal || terminal.sessionId !== sessionId) throw new Error('Unknown terminal in this session');
        if (method === 'terminal/output') return terminal.output();
        if (method === 'terminal/wait_for_exit') return terminal.wait(signal);
        if (method === 'terminal/release') terminals.delete(terminalId);
        return terminal.kill();
      }
      const creating = method === 'terminal/create';
      const directory = params.cwd ?? cwd;
      if (!isAbsolute(creating ? directory : path)) throw new Error('Expected an absolute host path');
      if (creating && params.outputByteLimit != null && (!Number.isSafeInteger(params.outputByteLimit) || params.outputByteLimit < 0))
        throw new Error('Invalid terminal output limit');
      const write = method === 'fs/write_text_file';
      const operation = creating ? 'Run on host' : write ? 'Overwrite file on host' : 'Read file on host';
      const details = creating ? { cwd: directory, command: params.command, args: params.args ?? [],
        environmentKeys: (params.env ?? []).map(e => e.name) } : { path, ...(write ? { bytes: Buffer.byteLength(params.content) }
        : { line: params.line, limit: params.limit }) };
      const { outcome } = await authorize({
        sessionId, toolCall: { toolCallId: randomUUID(), title: operation,
          content: [{ type: 'content', content: { type: 'text', text: JSON.stringify(details) } }] },
        options: [{ optionId:'deny', kind:'reject_once', name:'Reject' },
          { optionId:'once', kind:'allow_once', name:'Allow once' }],
      }, signal);
      signal.throwIfAborted();
      if (outcome.outcome !== 'selected' || outcome.optionId !== 'once') throw new Error('Host operation denied');
      if (creating) {
        const terminal = await launch(params, directory, signal, emit);
        terminals.set(terminal.terminalId, terminal);
        return { terminalId: terminal.terminalId };
      }
      if (write) {
        await writeFile(path, params.content, { encoding:'utf8', signal });
        return {};
      }
      const content = await readFile(path, { encoding:'utf8', signal });
      if (params.line == null && params.limit == null) return { content };
      const start = (params.line ?? 1) - 1;
      if (!Number.isSafeInteger(start) || start < 0 ||
          (params.limit != null && (!Number.isSafeInteger(params.limit) || params.limit < 0))) throw new Error('Invalid line range');
      return { content: content.split('\n').slice(start, params.limit == null ? undefined : start + params.limit).join('\n') };
    },
    async close() {
      lifetime.abort();
      const closing = [...terminals.values()].map(t => t.kill());
      terminals.clear();
      await Promise.all(closing);
    },
  };
}
