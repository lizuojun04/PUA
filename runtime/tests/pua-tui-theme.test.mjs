import assert from 'node:assert/strict';
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

test('/theme refreshes local packs, lists only themes and persists the plugin ID', async (t) => {
  const previous = process.env.HOME;
  const home = await mkdtemp(join(tmpdir(), 'pua-theme-'));
  process.env.HOME = home;
  t.after(async () => {
    if (previous === undefined) delete process.env.HOME;
    else process.env.HOME = previous;
    await rm(home, { recursive: true, force: true });
  });
  const { command } = await import('../agent-host/lib/tui/commands.js');
  const { clientPlugins } = await import('../agent-host/lib/tui/plugins.js');
  const install = async (id, contributions) => {
    const dir = join(home, '.pua', 'plugins', id);
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, 'plugin.json'), JSON.stringify({ apiVersion: 1, id, name: id, ...contributions }));
  };
  assert.deepEqual(clientPlugins(), []);
  const theme = { base: 'tide', colors: { h2: '#aAbBcC' } };
  await install('dusk', { name: 'After sunset', theme, icons: { sessions: { active: 'A' } } });
  await install('night', { theme });
  await install('marks', { icons: { sessions: { idle: 'I' } } });
  await install('broken', { theme: { colors: { text: 'green' } } });
  const settings = { theme: 'night' };
  let choice = 'dusk';
  const ui = {
    choose(title, rows, _, { selected }) {
      assert.equal(title, 'Colors');
      assert.deepEqual(rows.map(r => r.value), ['terminal', 'tide', 'night', 'plain', 'dusk']);
      assert.equal(rows.at(-1).label, 'After sunset');
      assert.equal(rows[selected].value, settings.theme);
      assert.equal(rows[selected].detail, 'Current');
      return choice;
    },
  };
  await command({ ui, settings }, 'theme');
  assert.equal(settings.theme, 'dusk');
  assert.equal(JSON.parse(await readFile(join(home, '.pua/config/tui/settings.json'), 'utf8')).theme, 'dusk');
  assert.ok(clientPlugins().some(p => p.id === 'marks'));
  choice = 'terminal';
  await command({ ui, settings }, 'theme');
  assert.equal(settings.theme, 'terminal');
});

test('local pack switches retain the other contributions and never enable Host code', async t => {
  const home = await mkdtemp(join(tmpdir(), 'pua-pack-'));
  const previous = process.env.HOME;
  process.env.HOME = home;
  t.after(async () => {
    if (previous === undefined) delete process.env.HOME;
    else process.env.HOME = previous;
    await rm(home, { recursive: true, force: true });
  });
  const dir = join(home, '.pua/plugins/test');
  await mkdir(dir, { recursive: true });
  const manifest = { apiVersion: 1, name: 'Test', id: 'lab', theme: { colors: { h3: '#224466' } },
    icons: { sessions: { running: '▶' } }, markdown: { fences: { plot: 'table' }, callouts: { sample: { title: 'Sample' } } },
    harness: { entry: 'adapter.mjs' } };
  await writeFile(join(dir, 'plugin.json'), JSON.stringify(manifest));
  const { clientPlugins, localPlugins } = await import('../agent-host/lib/tui/plugins.js');
  const settings = {};
  const toggle = key => localPlugins({ settings, ui: { choose(title, options, detail) {
    if (title === 'Local plugins') return 'lab';
    assert.equal(detail, 'plot · [!SAMPLE]');
    return key;
  } } });
  await toggle(null);
  assert.deepEqual(settings, {});
  await toggle('disabledIcons');
  assert.equal(clientPlugins()[0].icons, undefined);
  assert.equal(clientPlugins()[0].harness, undefined);
  assert.deepEqual(clientPlugins()[0].markdown, manifest.markdown);
  await toggle('disabledFences');
  await toggle('disabledIcons');
  assert.equal(clientPlugins()[0].markdown, undefined);
  assert.deepEqual(clientPlugins()[0].icons, manifest.icons);
  await toggle('theme');
  assert.equal(settings.theme, 'lab');
  await rm(dir, { recursive: true });
  assert.deepEqual(clientPlugins(true), []);
});
