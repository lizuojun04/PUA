import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { hostname, tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { test } from 'node:test';
import { HostState } from '../agent-host/lib/agents/host-state.js';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { HostDirectory, sshAlias } from '../agent-host/lib/service/host-directory.js';
import { Gateway } from '../agent-host/lib/gateway/gateway.js';

async function root(t) {
  const dir = await mkdtemp(join(tmpdir(), 'pua-host-name-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  return dir;
}

test('Host rename is shared with pairing, broadcast, persisted and reset without changing identity', async t => {
  const dir = await root(t);
  const state = new HostState(dir, () => ({ hostId: 'stable' }), async () => {});
  const gateway = new Gateway({ dataRoot: dir, hostName: state.name });
  const commands = createAgentCommands({ state });
  const seen = [];
  const controller = new AbortController();
  t.after(() => { controller.abort(); state.dispose(); });
  await state.watch(view => seen.push(view), controller.signal);
  assert.equal(seen[0].hostName, hostname());
  assert.equal(seen[0].hostname, hostname());
  const updated = commands['host-name']({ name: '  计算节点 🎨  ' });
  assert.equal(updated.hostName, '计算节点 🎨');
  assert.equal(gateway.name, updated.hostName);
  assert.equal(new HostState(dir).name.value, gateway.name);
  await delay(120);
  assert.equal(seen.at(-1).hostName, updated.hostName);
  assert.equal(seen.at(-1).hostId, 'stable');
  for (const name of [null, 'a\nb', 'a\x1b]2;x', 'x'.repeat(65)]) {
    assert.throws(() => commands['host-name']({ name }), { code: 'bad-request' });
  }
  gateway.rename('Desktop');
  assert.equal(state.view().hostName, 'Desktop');
  gateway.rename('  ');
  assert.equal(state.view().hostName, hostname());
  assert.equal(new HostState(dir).name.value, hostname());
});

test('SSH aliases remain routable and cache names by identity, including retarget and duplicate names', async t => {
  const dir = await root(t);
  const directory = new HostDirectory(dir);
  await directory.change({ action: 'add', record: sshAlias('lab') });
  directory.remember('lab', { hostId: 'a', hostName: 'A' });
  directory.remember('tunnel', { hostId: 'a', hostName: 'Renamed' });
  assert.equal(directory.name('lab'), 'Renamed');
  directory.remember('tunnel', { hostId: 'b', hostName: 'Renamed' });
  directory.remember('lab', { hostId: 'a', hostName: 'A2' });
  const reloaded = new HostDirectory(dir);
  assert.equal(reloaded.name('tunnel'), 'Renamed');
  const [row] = reloaded.display(await reloaded.read());
  assert.equal(row.name, 'A2');
  assert.equal(row.host, 'lab');
  assert.equal(row.id, 'ssh:lab');
});
