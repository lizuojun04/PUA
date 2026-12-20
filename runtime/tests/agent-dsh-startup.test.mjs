import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { dshHistory } from '../agent-host/lib/agents/dsh-history.js';
import { launchSettings } from '../agent-host/lib/managed/mcp-packages.js';

test('ACP DSH enriches history but hides only confirmed blank seeds', async t => {
  const home = await mkdtemp(join(tmpdir(), 'dsh-projections-'));
  t.after(() => rm(home, { force: true, recursive: true }));
  const cache = join(home, 'storages', 'session_projcache', 'sessions');
  await mkdir(cache, { recursive: true });
  const rows = [];
  for (const id of ['empty', 'prompt', 'fork', 'named', 'missing', 'broken', 'unknown']) {
    rows.push({ id, cwd: home, title: '', updatedAt: 0 });
    if (id === 'missing') continue;
    const record = {
      identity: { cwd: home, createdAt: 100, inheritedEventCount: id === 'fork' ? 2 : 0 },
      rows: {
        title: { val: id === 'named' ? 'title' : null },
        sessionListMetadata: { val: id === 'unknown' ? {} : { blank: id !== 'prompt', lastPromptAt: id === 'prompt' ? 200 : null } },
      },
    };
    await writeFile(join(cache, id + '.json'), id === 'broken' ? '{' : JSON.stringify({ record }));
  }
  const result = await dshHistory(rows, home);
  assert.deepEqual(result.map(row => row.id), rows.slice(1).map(row => row.id));
  assert.equal(result[0].updatedAt, 200);
  assert.equal(result[1].updatedAt, 100);
  assert.equal(result[2].title, 'title');
  assert.equal(result[3].updatedAt, 0);
});

test('PyPI xiaohongshu stdio launch fixes old entries without mutating the record or doubling flags', async () => {
  const settings = { transport: 'stdio', command: 'python3',
    args: ['-I', '/opt/dsh-go/dsh-go-bridge/lib/mobile/pypi_mcp.py', 'xiaohongshu-mcp-server', '0.1.1'] };
  const launch = args => launchSettings('', { ...settings, args });
  assert.deepEqual((await launch(settings.args)).args.slice(4), ['--transport', 'stdio']);
  assert.equal(settings.args.length, 4);
  for (const flags of [['--transport', 'stdio'], ['--transport=stdio']]) {
    assert.deepEqual((await launch([...settings.args, ...flags])).args.slice(4), flags);
  }
  assert.equal((await launch([...settings.args.slice(0, 2), 'different', '1.0'])).args.length, 4);
});

test('AgentHub ignores the ACP directory fallback when matching a failed session and restoring titles', async t => {
  const { AgentHub } = await import('../agent-host/lib/agents/hub.js');
  const home = await mkdtemp(join(tmpdir(), 'dsh-session-list-'));
  const previous = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  t.after(async () => {
    if (previous == null) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = previous;
    await rm(home, { force: true, recursive: true });
  });
  const cache = join(home, 'storages', 'session_projcache', 'sessions');
  await mkdir(cache, { recursive: true });
  for (const id of ['failed', 'normal']) {
    const rows = {
      title: { val: id === 'failed' ? null : 'Recovered' },
      sessionListMetadata: { val: { blank: id === 'failed', lastPromptAt: 500 } },
    };
    await writeFile(join(cache, id + '.json'), JSON.stringify({ record: { identity: { cwd: home }, rows } }));
  }
  const list = async () => ['failed', 'normal'].map(id => ({
    id, cwd: home, updatedAt: 0, title: { text: 'DSH', source: 'fallback' },
  }));
  const hub = new AgentHub({ dataRoot: home, load: async () => ({}),
    adapters: [{ id: 'acp:dsh', descriptor: { label: 'DSH' }, catalog: { list } }] });
  t.after(() => hub.dispose());
  const summaries = await hub.sessions('acp:dsh');
  assert.deepEqual(summaries.map(r => [r.id, r.title, r.updatedAt]), [['normal', 'Recovered', 500]]);
});
