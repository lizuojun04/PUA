import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as PhoneHub } from '../bridge/pua-bridge/lib/agents/hub.js';
import { permissionControls } from '../agent-host/lib/agents/harnesses/opencode/permissions.js';
import { permissionModes } from '../agent-host/lib/agents/harnesses/dsh/permissions.js';
import { command } from '../agent-host/lib/tui/commands.js';

const full = 'full-access';
const flag = '--dangerously-skip-permissions';
const modes = {
  codex: ['auto', full, 'plan'],
  claude: ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
  agy: ['default', 'accept-edits', 'plan'],
  kimi: ['default', 'auto', 'yolo'],
  dsh: ['workspace-write', 'danger-full-access'],
  zcode: ['guarded', 'yolo'],
  opencode: ['build', 'plan', full],
  pi: [],
};

async function fixture(t, id, Hub = AgentHub) {
  const dataRoot = await mkdtemp(join(tmpdir(), 'pua-permission-'));
  const opened = [];
  const backend = {
    id, bundled: id === 'dsh' && Hub === PhoneHub, descriptor: { label: 'Harness' },
    detect: async () => ({ installed: true }),
    async open(target, host) {
      const ref = { backendId: id, sessionId: target.sessionId ?? String(opened.length) };
      const ids = modes[id].filter(mode => mode !== 'bypassPermissions' || host.allowBypass);
      let mode = ids[0], send = () => {};
      const session = {
        host, ref, target, cwd: target.cwd, status: 'idle', calls: [],
        capabilities: ids.length ? { modes: {
          current: () => mode,
          list: () => ids.map(id => ({ id, label: id })),
          async set(value) {
            assert.ok(ids.includes(value));
            session.calls.push(value);
            if (backend.reject === value) throw new Error('policy refused');
            mode = value;
            send([{ type: 'mode.changed', modeId: value }]);
          },
        } } : {},
        async history() { return [{ type: 'session.ready', permissionMode: mode, sessionId: ref.sessionId }]; },
        subscribe(listener) { send = listener; return () => { send = () => {}; }; },
        async dispose() { this.status = 'disposed'; },
      };
      opened.push(session);
      await backend.onOpen?.(session);
      return session;
    },
  };
  const hub = new Hub({ dataRoot, adapters: [backend], load: async () => ({}) });
  t.after(async () => { await hub.dispose(); await rm(dataRoot, { recursive: true, force: true }); });
  const start = (mode, sessionId) => hub.start({ backendId: id, mode, target: {
    kind: sessionId ? 'resume' : 'create', sessionId, cwd: dataRoot,
  } });
  const read = async key => (await hub.capabilities(key)).modes;
  return { start, read, hub, opened, backend };
}

for (const [id, action] of Object.entries({
  codex: full, claude: 'bypassPermissions', agy: null, kimi: 'auto', dsh: 'danger-full-access',
  zcode: 'yolo', opencode: full, pi: null,
})) {
  test(id + ': the Host starts in Full Access and exposes a single last row', async t => {
    const { start, read, hub, opened } = await fixture(t, id);
    const [row] = await hub.list();
    assert.equal(row.features.defaultMode, full);
    assert.equal(row.features.defaultModes.at(-1), full);
    const key = await start();
    const { current, options } = await read(key);
    assert.equal(current, full);
    assert.equal(options.at(-1).label, 'Full Access');
    assert.deepEqual(options.map(o => o.id), [...modes[id].filter(o => o !== action), full]);
    assert.deepEqual(opened[0].calls, action ? [action] : []);
    assert.equal(opened.length, 1);
    const events = [];
    hub.attach(key, frame => events.push(...frame.events ?? []));
    if (id === 'agy') assert.deepEqual(opened[0].host.launchArgs, [flag]);
    if (action) {
      await hub.setMode(key, options[0].id);
      await hub.setMode(key, full);
      assert.deepEqual(events.filter(e => e.type === 'mode.changed').map(e => e.modeId), [options[0].id, full]);
    }
    assert.equal(opened.length, 1);
  });
}

test('a saved lower default, an explicit selection, and an old session take precedence', async t => {
  const { start, read, hub, opened } = await fixture(t, 'kimi');
  await hub.state.preferences({ backend: 'kimi', mode: 'yolo' });
  assert.equal((await read(await start())).current, 'yolo');
  assert.equal((await read(await start('default'))).current, 'default');
  assert.equal((await read(await start(undefined, 'old'))).current, 'default');
  assert.deepEqual(opened[2].calls, []);
  await hub.state.preferences({ backend: 'kimi', mode: null });
  assert.equal((await read(await start())).current, full);
});

test('AGY reload is isolated, refuses busy turns and never submits while switching', async t => {
  const { start, read, hub, opened, backend } = await fixture(t, 'agy');
  const first = await start();
  const second = await start('default');
  const updates = [];
  hub.attach(first, frame => updates.push(...frame.events ?? []));
  assert.ok((await read(first)).options.slice(0, -1).every(o => o.reload));
  opened[0].status = 'running';
  await assert.rejects(hub.setMode(first, 'plan'), { code: 'agent-busy' });
  opened[0].status = 'idle';
  const gate = Promise.withResolvers();
  backend.onOpen = () => gate.promise;
  const change = hub.setMode(first, 'plan');
  await assert.rejects(hub.setMode(first, 'default'), { code: 'agent-busy' });
  await assert.rejects(hub.submit(first, { text: 'wait' }), { code: 'agent-busy' });
  gate.resolve();
  assert.deepEqual(await change, { mode: 'plan' });
  assert.equal(opened[0].status, 'disposed');
  assert.equal(opened[1].status, 'idle');
  assert.equal(opened[2].target.sessionId, opened[0].ref.sessionId);
  assert.equal(opened[2].host.launchArgs, undefined);
  assert.equal((await read(first)).options.at(-1).reload, true);
  assert.equal((await read(second)).current, 'default');
  assert.deepEqual(await hub.setMode(first, full), { mode: full });
  assert.deepEqual(opened[3].host.launchArgs, [flag]);
  assert.equal(updates.filter(e => e.type === 'configuration.changed').length, 2);
  assert.equal(updates.filter(e => e.type === 'mode.changed').at(-1).modeId, full);
});

test('Claude reloads on demand, rolls back failed elevation and reuses a capable process', async t => {
  const { start, read, hub, opened, backend } = await fixture(t, 'claude');
  const key = await start('default');
  assert.ok((await read(key)).options.at(-1).reload);
  backend.reject = 'bypassPermissions';
  await assert.rejects(hub.setMode(key, full), { code: 'permission-mode-failed' });
  assert.equal(opened[1].status, 'disposed');
  assert.equal(opened[2].status, 'idle');
  assert.equal((await read(key)).current, 'default');
  backend.reject = null;
  await hub.setMode(key, full);
  assert.equal(opened[3].host.allowBypass, true);
  await hub.setMode(key, 'plan');
  assert.equal((await read(key)).options.at(-1).reload, undefined);
  await hub.setMode(key, full);
  assert.equal(opened.length, 4);
});

test('a rejected start never publishes an elevated session', async t => {
  const { start, hub, backend, opened } = await fixture(t, 'claude');
  backend.reject = 'bypassPermissions';
  await assert.rejects(start(), { code: 'permission-mode-failed', message: 'policy refused' });
  assert.equal(opened[0].status, 'disposed');
  assert.equal(hub.liveSessions().length, 0);
});

test('embedded DSH uses the same full-access preset and checks the native acknowledgement', async t => {
  const { start, opened } = await fixture(t, 'dsh', PhoneHub);
  await start();
  assert.deepEqual(opened[0].calls, ['danger-full-access']);
  const caps = permissionModes({ current: 'read-only', options: [] }, async () => ({ currentValue: 'read-only' }), () => {});
  await assert.rejects(caps.set('danger-full-access'), { code: 'permission-mode-failed' });
  assert.equal(caps.current(), 'read-only');
});

test('OpenCode automatic approvals are session scoped and only pick native allow-once', async () => {
  const controls = () => permissionControls({ agentModes: () => null, whileIdle: fn => fn(), emit() {} });
  const a = controls(), b = controls();
  const once = { optionId: 'once', kind: 'allow_once' };
  const options = [{ optionId: 'always', kind: 'allow_always' }, once];
  await a.modes.set(full);
  assert.equal(a.selectPermission({ options }), once);
  assert.equal(a.selectPermission({ options: options.slice(0, 1) }), undefined);
  assert.equal(b.selectPermission({ options }), undefined);
  await a.modes.set('default');
  assert.equal(a.selectPermission({ options }), undefined);
});

test('TUI puts the tick and reload indicator on the rows reported by the host', async t => {
  const { start, read, hub } = await fixture(t, 'agy');
  const key = await start('default');
  const app = { key, current: { label: 'Example' }, ui: { menu: (title, rows) => ({ title, rows }) },
    call: async () => ({ modes: await read(key) }) };
  const menu = () => command(app, 'permissions');
  const { title, rows } = await menu();
  assert.equal(title, 'permissions · Example');
  assert.match(rows[0].label, /^✓ /);
  assert.equal(rows.at(-1).group, 1);
  assert.match(rows.at(-1).detail, /↻ Reload$/);
  await hub.setMode(key, full);
  const selected = (await menu()).rows;
  assert.equal(selected.at(-1).label, '✓ Full Access');
  assert.doesNotMatch(selected.at(-1).detail, /Reload/);
  assert.match(selected[0].detail, /↻ Reload$/);
});

test('new-session options preserve an explicit lower mode and never send PUA IDs to ACP', async () => {
  const { initialOptions } = await import('../agent-host/lib/agents/session-setup.js');
  const fields = [{
    id: 'permission', category: 'mode', type: 'select', currentValue: 'default',
    options: [{ name: 'Default', value: 'default' }, { name: 'Auto', value: 'auto' }],
  }];
  const initial = initialOptions(fields, { id: 'auto' }, full);
  assert.deepEqual(initial.fields[0].options, ['Default · default', 'Full Access']);
  assert.deepEqual(initial.changes({ field0: 'Default · default' }), {
    mode: 'default', configOptions: [{ configId: 'permission', value: 'default' }],
  });
  const explicit = initialOptions(fields, { id: 'auto' }, 'default');
  assert.deepEqual(explicit.changes({ field0: 'Full Access' }), {
    mode: full, configOptions: [{ configId: 'permission', value: 'auto' }],
  });
  const synthetic = initialOptions(fields, { id: full }, 'default');
  assert.deepEqual(synthetic.changes({ field0: 'Full Access' }), { mode: full, configOptions: [] });
  const launchOnly = initialOptions(fields, { process: true }, 'default');
  assert.deepEqual(launchOnly.changes({ field0: 'Full Access' }), { mode: full, configOptions: [] });
});

test('phone DSH driver relays live changes from the native preset service', async t => {
  const { DshBackend } = await import('../bridge/pua-bridge/lib/mobile/dsh-backend.js');
  const dataRoot = await mkdtemp(join(tmpdir(), 'pua-phone-permission-'));
  const options = modes.dsh.map(id => ({ id, label: id }));
  const changed = [];
  const engine = {
    async start() {}, async stop() {},
    async request({ op, preset, sessionId, cwd }) {
      if (op === 'open') return {
        cwd, events: [], model: 'lab', effort: { levels: [] }, presets: { current: 'workspace-write', options },
      };
      if (op === 'permission') {
        changed.push({ sessionId, preset });
        return { currentValue: preset };
      }
      if (op === 'models') return [];
      assert.equal(op, 'close');
    },
  };
  const hub = new PhoneHub({ dataRoot, adapters: [new DshBackend(engine)], load: async () => ({}) });
  t.after(async () => { await hub.dispose(); await rm(dataRoot, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'dsh', target: { kind: 'create', cwd: dataRoot } });
  const sessionId = key.split('/')[1];
  assert.deepEqual(changed, [{ sessionId, preset: 'danger-full-access' }]);
  assert.equal((await hub.capabilities(key)).modes.current, full);
  engine.onEvents(sessionId, [{ type: 'dsh.presets', presets: { current: 'workspace-write', options } }]);
  assert.equal((await hub.capabilities(key)).modes.current, 'workspace-write');
});
