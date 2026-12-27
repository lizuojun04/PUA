import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { startAgentHost } from '../agent-host/lib/server.js';

function cleanup(t) {
  const undo = [];
  t.after(async () => { for (const run of undo.reverse()) await run(); });
  return run => undo.push(run);
}

test('gateway: closing immediately after a state change does not write to ended SSE watchers', async t => {
  const undo = cleanup(t);
  const root = mkdtempSync(join(tmpdir(), 'gw-sse-close-'));
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: root,
    gateway: { name: 'close-race', listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home: root, env: { PATH: '' } },
  });
  undo(() => rmSync(root, { recursive: true, force: true }));
  const url = new URL(host.url), token = url.searchParams.get('token');
  const watch = await fetch(`${url.origin}/pua/v1/gateway?watch=1`, {
    headers: { authorization: `Bearer ${token}` },
  });
  const reader = watch.body.getReader();
  await reader.read();
  host.gateway.rename('closing-now');
  await host.close();
  await reader.cancel().catch(() => {});
});
