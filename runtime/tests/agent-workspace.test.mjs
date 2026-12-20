// Exercise the same owner command on Android and the standalone SSH host, without DSH.
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

for (const base of ['bridge/dsh-go-bridge', 'agent-host']) {
  const { AgentHub } = await import('../' + base + '/lib/agents/hub.js');
  const { createAgentCommands, runAgentCommand } = await import('../' + base + '/lib/agents/commands.js');
  test(base + ' browses live and saved agent workspaces without starting DSH', async t => {
    const dir = await mkdtemp(join(tmpdir(), 'agent-workspace-'));
    const cwd = join(dir, 'workspace');
    await mkdir(join(cwd, 'docs'), { recursive: true });
    await writeFile(join(cwd, 'docs', '结果.md'), '第一行\r\nsecond\nthird');
    await writeFile(join(cwd, 'image.bin'), Buffer.from([1, 0, 3, 4]));
    await writeFile(join(dir, 'outside'), 'private');
    await symlink(dir, join(cwd, 'escape'));
    await symlink('docs/结果.md', join(cwd, 'AGENTS.md'));
    await symlink('AGENTS.md', join(cwd, 'CLAUDE.md'));
    await symlink('../outside', join(cwd, 'outside.md'));
    await symlink('missing', join(cwd, 'broken.md'));
    await symlink('loop.md', join(cwd, 'loop.md'));
    let opens = 0;
    const backendId = base === 'agent-host' ? 'codex' : 'acp:agy';
    const backend = {
      id: backendId, descriptor: { label: backendId },
      catalog: { list: async () => [{ id: 'saved', cwd }] },
      async open(target) {
        opens++;
        return { ref: { backendId, sessionId: target.sessionId }, cwd, status: 'idle',
          capabilities: { native: {} }, history: async () => [], subscribe: () => () => {}, dispose: async () => {} };
      },
    };
    const hub = new AgentHub({ dataRoot: dir, load: async () => ({
      codexBackend: backendId === 'codex' ? backend : { id: 'codex' },
      claudeBackend: { id: 'claude' },
      ACP_PRESETS: backendId === 'acp:agy' ? [backend] : [],
      createAcpBackend: spec => spec,
    }) });
    t.after(async () => { await hub.dispose(); await rm(dir, { recursive: true, force: true }); });
    const commands = createAgentCommands(hub);
    const key = await hub.start({ backendId, target: { kind: 'resume', sessionId: 'live', cwd } });
    const call = (action, path, extra) => runAgentCommand(commands, { op: 'workspace', key, path, action, ...extra });
    assert.ok((await call('list', cwd)).result.entries.some(x => x.name === 'docs' && x.type === 'directory'));
    const listing = (await call('list', cwd)).result.entries;
    const type = name => listing.find(entry => entry.name === name).type;
    assert.equal(type('CLAUDE.md'), 'file');
    for (const name of ['outside.md', 'broken.md', 'loop.md', 'escape']) assert.equal(type(name), 'other');
    const search = (await call('search', '', { query: '.md' })).result.matches;
    assert.deepEqual(search.map(item => item.path).sort(), ['AGENTS.md', 'CLAUDE.md', 'docs/结果.md']);
    const alias = (await call('read', 'CLAUDE.md', { offset: 1, limit: 1 })).result;
    assert.equal(alias.text, '第一行');
    assert.equal(alias.absolutePath, join(cwd, 'CLAUDE.md'));
    await rm(join(cwd, 'AGENTS.md'));
    await symlink('../outside', join(cwd, 'AGENTS.md'));
    assert.equal((await call('read', 'CLAUDE.md', { offset: 1, limit: 1 })).error.code, 'workspace-file/outside-workspace');
    const path = 'docs/结果.md';
    assert.deepEqual((await call('search', '', { query: '结果' })).result.matches, [{ path, kind: 'file' }]);
    assert.equal((await call('stat', path)).result.absolutePath, join(cwd, path));
    const first = (await call('read', path, { offset: 1, limit: 2 })).result;
    assert.equal(first.text, '第一行\nsecond');
    assert.equal(first.eof, false);
    assert.equal((await call('read', path, { offset: 3, limit: 2 })).result.text, 'third');
    const bytes = (await call('bytes', 'image.bin', { offset: 1, length: 2 })).result;
    assert.deepEqual([...Buffer.from(bytes.data, 'base64')], [0, 3]);
    assert.equal((await call('read', 'image.bin', { offset: 1, limit: 2 })).error.code, 'workspace-file/not-text');
    for (const path of ['../outside', join(dir, 'outside'), 'escape/outside']) {
      assert.equal((await call('stat', path, { cwd: dir })).error.code, 'workspace-file/outside-workspace');
    }
    assert.equal((await call('list', '', { key: backendId + '/missing' })).error.code, 'workspace-file/not-found');
    assert.equal((await call('list', '', { key: backendId + '/saved' })).ok, true);
    await hub.close(key);
    assert.equal((await call('list', cwd)).ok, true);
    assert.equal(opens, 1);
  });
}
