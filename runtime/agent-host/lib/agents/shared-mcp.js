import { MCP_MANAGER } from './mcp-names.js';
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

const { url, token } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const name = process.argv[3];
const managed = process.argv[4] === '--lazy';
let catalog;
const discovery = [
  { name: 'list_tools', description: 'Discover tools and their input schemas on ' + name + ' before calling them.',
    inputSchema: { type: 'object', properties: { cursor: { type: 'string' } } } },
  { name: 'call_tool', description: 'Run a tool from list_tools on ' + name + '.',
    inputSchema: { type: 'object', required: ['tool'], properties: { tool: { type: 'string' }, arguments: { type: 'object' } } } },
];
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
    if (method === 'tools/catalog') {
      catalog ??= body.tools.length ? body.tools : discovery;
      send({ id, result: { tools: catalog } });
      return;
    }
    const result = catalog === discovery && method === 'tools/list'
      ? { content: [{ type: 'text', text: JSON.stringify(body) }] } : body;
    send({ id, result });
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
    send({ id, result: { protocolVersion: params.protocolVersion, capabilities: name === MCP_MANAGER ? { tools: {} } : { tools: {}, resources: {} },
      ...(name === MCP_MANAGER && {
        instructions: 'Prefer a matching MCP over UI automation. Use mcp_list on the session Host, then mcp_tools and mcp_call. Grants work immediately. Use mcp_grant or mcp_revoke only on explicit user request. Never reinstall offline servers or edit CLI files to bypass access controls.',
      }),
      serverInfo: { name, version: '1.0' } } });
  } else if (managed && method === 'tools/list') {
    if (catalog) send({ id, result: { tools: catalog } });
    else void forward(id, 'tools/catalog', {});
  } else if (catalog === discovery && method === 'tools/call') {
    const input = params?.arguments ?? {};
    if (params?.name === 'list_tools') void forward(id, 'tools/list', { cursor: input.cursor });
    else if (params?.name === 'call_tool' && typeof input.tool === 'string') {
      void forward(id, 'tools/call', { name: input.tool, arguments: input.arguments });
    } else send({ id, error: { code: -32602, message: 'expected list_tools or call_tool with tool name' } });
  } else if (['tools/list', 'tools/call', 'resources/list', 'resources/templates/list', 'resources/read'].includes(method)) void forward(id, method, params);
  else if (method === 'notifications/cancelled') calls.get(params.requestId)?.abort();
  else if (method === 'ping') send({ id, result: {} });
  else if (id !== undefined) send({ id, error: { code: -32601, message: 'method not found' } });
}).on('close', () => { for (const abort of calls.values()) abort.abort(); });
