// A separate, untrusted stdio endpoint for each granted server. The backend
// sees neither the upstream command nor its environment and HTTP credentials.
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

const { url, token } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const name = process.argv[3];
const calls = new Map();
const send = message => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n');

async function forward(id, method, params) {
  const abort = new AbortController();
  calls.set(id, abort);
  try {
    const response = await fetch(url, {
      method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json' },
      body: JSON.stringify({ mcp: name, method, params }), signal: abort.signal,
    });
    const body = await response.json();
    if (!response.ok) {
      send({ id, error: { code: -32000, message: body.error } });
      return;
    }
    send({ id, result: body });
  } catch {
    if (!abort.signal.aborted) send({ id, error: { code: -32000, message: 'mcp-relay-offline' } });
  } finally {
    calls.delete(id);
  }
}

createInterface({ input: process.stdin }).on('line', line => {
  let message;
  try { message = JSON.parse(line); } catch { return; }
  const { id, method, params } = message;
  if (method === 'initialize') {
    send({ id, result: { protocolVersion: params.protocolVersion, capabilities: { tools: {} },
      ...(name === 'dsh_go_mcp' && {
        instructions: 'For searches or app tasks, prefer a matching MCP over phone UI automation. If no direct tool matches, use mcp_list to discover granted servers, then mcp_tools and mcp_call. Do not reinstall an offline server.',
      }),
      serverInfo: { name, version: '1.0' } } });
  } else if (method === 'tools/list' || method === 'tools/call') void forward(id, method, params);
  else if (method === 'notifications/cancelled') calls.get(params.requestId)?.abort();
  else if (method === 'ping') send({ id, result: {} });
  else if (id !== undefined) send({ id, error: { code: -32601, message: 'method not found' } });
}).on('close', () => { for (const abort of calls.values()) abort.abort(); });
