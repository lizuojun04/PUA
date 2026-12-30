import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

for (const base of ['bridge/pua-bridge', 'agent-host']) {
  const { AgentHub } = await import('../' + base + '/lib/agents/hub.js');
  const { createAgentCommands, runAgentCommand } = await import('../' + base + '/lib/agents/commands.js');
  test(base + ' browses live and saved agent workspaces without starting DSH', async t => {
    const dir = await mkdtemp(join(tmpdir(), 'agent-workspace-'));
    const cwd = join(dir, 'workspace');
    await mkdir(join(cwd, 'docs'), { recursive: true });
    await writeFile(join(cwd, 'docs', '结果.md'), '第一行\r\nsecond\nthird');
    await writeFile(join(cwd, 'image.bin'), Buffer.from([1, 0, 3, 4]));
    await writeFile(join(dir, 'outside'), 'sibling file');
    await symlink(dir, join(cwd, 'escape'));
    await symlink('docs/结果.md', join(cwd, 'AGENTS.md'));
    await symlink('AGENTS.md', join(cwd, 'CLAUDE.md'));
    await symlink('../outside', join(cwd, 'outside.md'));
    await symlink('missing', join(cwd, 'broken.md'));
    await symlink('loop.md', join(cwd, 'loop.md'));
    const image = 'sandbox:/mnt/data/%E5%9B%BE%20one.png';
    const reply = { type: 'assistant.message', blocks: [
      { type: 'text', text: '![chart](' + image + ') [Download](sandbox:/mnt/data/PUA.apk)' },
    ] };
    let opens = 0;
    const backendId = base === 'agent-host' ? 'codex' : 'agy';
    const backend = {
      id: backendId, descriptor: { label: backendId },
      catalog: {
        list: async () => [{ id: 'saved', cwd }],
        preview: async () => ({ events: [reply] }),
      },
      async open(target) {
        opens++;
        return { ref: { backendId, sessionId: target.sessionId }, cwd, status: 'idle',
          capabilities: { native: {} }, history: async () => [reply], subscribe: () => () => {}, dispose: async () => {} };
      },
    };
    const hub = new AgentHub({ dataRoot: dir, load: async () => ({
      codexBackend: backendId === 'codex' ? backend : { id: 'codex' },
      claudeBackend: { id: 'claude' },
      ACP_PRESETS: backendId === 'agy' ? [{ ...backend, key: backendId }] : [],
      createAcpBackend: spec => spec,
    }) });
    t.after(async () => { await hub.dispose(); await rm(dir, { recursive: true, force: true }); });
    const commands = createAgentCommands(hub);
    const key = await hub.start({ backendId, target: { kind: 'resume', sessionId: 'live', cwd } });
    const call = (action, path, extra) => runAgentCommand(commands, { op: 'workspace', key, path, action, ...extra });
    const saved = backendId + '/saved';
    const outside = 'workspace-file/outside-workspace';
    assert.deepEqual([...hub.sandboxFiles(key)], ['/mnt/data/图 one.png', '/mnt/data/PUA.apk']);
    assert.equal((await call('stat', image, { key: saved })).error.code, outside);
    assert.equal((await call('list', image)).error.code, outside);
    assert.equal((await call('search', image, { query: 'x' })).error.code, outside);
    assert.equal((await call('stat', 'sandbox:/mnt/data/other.png')).error.code, outside);
    assert.equal((await call('stat', '/mnt/data/other.png')).error.code, outside);
    assert.equal((await call('stat', 'sandbox:/mnt/data/%2E%2E/other.png')).error.code, outside);
    assert.equal((await call('list', 'escape')).error.code, outside);
    assert.equal((await call('list', dir)).error.code, outside);
    assert.equal((await call('search', dir, { query: 'outside' })).error.code, outside);
    await hub.preview(backendId, 'saved', { cwd });
    assert.deepEqual(hub.sandboxFiles(saved), hub.sandboxFiles(key));
    assert.ok((await call('list', cwd)).result.entries.some(x => x.name === 'docs' && x.type === 'directory'));
    const listing = (await call('list', cwd)).result.entries;
    const type = name => listing.find(entry => entry.name === name).type;
    assert.equal(type('CLAUDE.md'), 'file');
    assert.equal(type('outside.md'), 'file');
    for (const name of ['broken.md', 'loop.md', 'escape']) assert.equal(type(name), 'other');
    const search = (await call('search', '', { query: '.md' })).result.matches;
    assert.deepEqual(search.map(item => item.path).sort(), ['AGENTS.md', 'CLAUDE.md', 'docs/结果.md', 'outside.md']);
    const alias = (await call('read', 'CLAUDE.md', { offset: 1, limit: 1 })).result;
    assert.equal(alias.text, '第一行');
    assert.equal(alias.absolutePath, join(cwd, 'CLAUDE.md'));
    await rm(join(cwd, 'AGENTS.md'));
    await symlink('../outside', join(cwd, 'AGENTS.md'));
    assert.equal((await call('read', 'CLAUDE.md', { offset: 1, limit: 1 })).result.text, 'sibling file');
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
      assert.equal((await call('stat', path)).result.bytes, 12);
      assert.equal((await call('read', path, { key: saved, offset: 1, limit: 1 })).result.text, 'sibling file');
    }
    assert.equal((await call('stat', join(dir, 'outside'), { key: backendId + '/missing' })).error.code, 'workspace-file/not-found');
    assert.equal((await call('list', '', { key: backendId + '/missing' })).error.code, 'workspace-file/not-found');
    assert.equal((await call('list', '', { key: backendId + '/saved' })).ok, true);
    await hub.close(key);
    assert.ok(hub.sandboxFiles(key).has('/mnt/data/PUA.apk'));
    assert.equal((await call('list', cwd)).ok, true);
    assert.equal((await call('stat', '../outside')).result.bytes, 12);
    assert.equal(opens, 1);
  });
}

test('only session reply links can name a sandbox file, even across streaming boundaries', async () => {
  const { SandboxLinks, sandboxPath } = await import('../agent-host/lib/agents/sandbox-links.js');
  const links = new SandboxLinks();
  const text = '![image](sandbox:/mnt/data/name%2520.png#one) [file](<sandbox:/mnt/data/文 档.zip>)';
  links.accept({ type: 'user.message', text });
  links.accept({ type: 'assistant.delta', delta: { kind: 'reasoning', text } });
  assert.equal(links.files.size, 0);
  for (const char of text) links.accept({ type: 'assistant.delta', delta: { kind: 'text', text: char } });
  assert.deepEqual([...links.files], ['/mnt/data/name%20.png', '/mnt/data/文 档.zip']);
  for (const part of ['../x', '%2E%2e/x', 'a%2f..%2fx', '%FF', '/etc', 'a%00b', 'a%5cb', '']) {
    assert.equal(sandboxPath('sandbox:/mnt/data/' + part), undefined);
  }
});

for (const base of ['bridge/pua-bridge', 'agent-host']) {
  test(base + ' previews files in sibling projects without an adapter-specific media root', async t => {
    const { workspaceFiles } = await import('../' + base + '/lib/agents/workspace.js');
    const dir = await mkdtemp(join(tmpdir(), 'session-images-'));
    t.after(() => rm(dir, { recursive: true, force: true }));
    const cwd = join(dir, 'PUA');
    const root = join(dir, 'ptv', '.harness-tmp');
    const preview = join(root, 'jammy-final.png');
    await mkdir(cwd);
    await mkdir(root, { recursive: true });
    await writeFile(preview, 'picture');
    await symlink(preview, join(cwd, 'preview.png'));
    const read = (action, path, offset = 0) => workspaceFiles(cwd, { action, path, length: 4, offset });
    const meta = await read('stat', preview);
    for (const path of [preview, '../ptv/.harness-tmp/jammy-final.png', 'preview.png']) {
      const page = await read('bytes', path);
      const last = await read('bytes', path, 4);
      assert.equal(page.version, meta.version);
      assert.equal(last.version, meta.version);
      assert.equal(page.eof, false);
      assert.equal(last.eof, true);
      assert.equal(Buffer.from(page.data, 'base64').toString() + Buffer.from(last.data, 'base64').toString(), 'picture');
    }
    await assert.rejects(read('bytes', root), { code: 'workspace-file/not-allowed' });
    await assert.rejects(read('bytes', '/dev/null'), { code: 'workspace-file/not-allowed' });
    await assert.rejects(read('stat', join(root, 'missing.png')), { code: 'workspace-file/not-found' });
  });
}
