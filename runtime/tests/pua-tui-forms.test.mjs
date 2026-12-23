import assert from 'node:assert/strict';
import { test } from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { App } from '../agent-host/lib/tui/app.js';
import { connect } from '../agent-host/lib/tui/link.js';
import { installation } from '../agent-host/lib/tui/installation.js';
import { agents, channels } from '../agent-host/lib/tui/manage.js';
import { mcpForm } from '../agent-host/lib/tui/provider-tools.js';
import { jobs } from '../agent-host/lib/tui/work.js';
import { hive } from '../agent-host/lib/tui/hive.js';
import { cancel } from '../agent-host/lib/tui/ui.js';

function fixture(call) {
  const frames = [];
  const app = new App((frame) => frames.push(frame));
  app.link = { alias: 'lab', call };
  app.agent = 'codex';
  app.agents = [{ id: 'codex', label: 'Codex', installed: true }];
  app.refresh = async () => {};
  const current = () => frames.at(-1).menu;
  async function answer(data) {
    await app.input({ id: current().id, ...data });
    await tick();
  }
  async function choose(label, filter) {
    const index = current().rows.findIndex((row) => row.label === label);
    assert.notEqual(index, -1, label);
    await answer({ index, filter });
  }
  const back = () => answer({ cancel: true });
  const change = (action, values = {}, focus = action) =>
    answer({ action, focus, values: { ...current().form.values, ...values }, first: 2 });
  return { app, frames, current, answer, choose, back, change };
}

test('install pushes go to the requesting window, independently of the foreground chat', async (t) => {
  const requests = [];
  const frame = (f) => socket.onmessage({ data: JSON.stringify(f) });
  let socket;
  const original = globalThis.WebSocket;
  t.after(() => {
    globalThis.WebSocket = original;
  });
  globalThis.WebSocket = class {
    constructor() {
      socket = this;
      queueMicrotask(() => frame({ op: 'ready' }));
    }
    send(text) {
      const message = JSON.parse(text);
      assert.equal(message.lang, 'en');
      if (message.op === 'info') return frame({ id: message.id, ok: true, result: {} });
      requests.push(message);
    }
    close() {}
  };
  const link = await connect('', { url: 'http://localhost', token: '' });
  const progress = [],
    chat = [];
  const watching = link.call({ op: 'watch', key: 'session' }, (e) => chat.push(e));
  frame({ id: requests[0].id, ok: true, result: { attached: true } });
  const job = link.call({ op: 'install', backend: 'acp:dsh' }, undefined, (e) => progress.push(e.stage));
  const id = requests[1].id;
  frame({ op: 'install-progress', requestId: id + 1, stage: 'output' });
  frame({ op: 'install-progress', requestId: id, stage: 'starting' });
  frame({ op: 'event', key: 'session' });
  frame({ op: 'install-progress', requestId: id, stage: 'retrying' });
  frame({ id, ok: true, result: { ok: true } });
  frame({ op: 'install-progress', requestId: id, stage: 'failed' });
  frame({ op: 'closed', key: 'session' });
  await watching;
  assert.deepEqual(await job, { ok: true });
  assert.deepEqual(progress, ['starting', 'retrying']);
  assert.equal(chat.length, 3);
  link.close();
});

test('confirmation opens immediately, failed install never shows success and returns to Install', async () => {
  const pending = Promise.withResolvers();
  const { app, frames, current, choose } = fixture(async ({ op }, _, report) => {
    assert.equal(op, 'install');
    report({ manager: 'npm', stage: 'starting' });
    return pending.promise;
  });
  app.agents = [{ id: 'acp:dsh', label: 'DSH', install: true }];
  const run = agents(app, 'acp:dsh');
  await choose('Install');
  await choose('Confirm');
  const { progress } = frames.at(-1);
  assert.equal(progress.manager, 'npm');
  assert.equal(progress.percent, undefined);
  const update = frames.at(-1).update;
  pending.resolve({ ok: false, tail: ['no space left'] });
  await tick();
  assert.equal(frames.at(-1).progress.failed, true);
  assert.equal(frames.at(-1).progress.detail, 'no space left');
  app.ui.answer({ id: update });
  await tick();
  assert.equal(current().rows[current().selected].label, 'Install');
  assert.ok(!frames.some((f) => f.notice?.includes('saved')));
  await assert.rejects(
    (async () => {
      app.ui.answer({ id: current().id, cancel: true });
      await run;
    })(),
    (e) => e === cancel,
  );
});

test('installation can be hidden without losing completion or replacing a later menu', async () => {
  const { app, frames } = fixture();
  const pending = Promise.withResolvers();
  const run = installation(app, 'Test', async (report) => {
    report({ stage: 'output', manager: 'agy', text: 'Downloaded 8/32 MB' });
    await pending.promise;
    return { ok: true };
  });
  assert.equal(frames.at(-1).progress.percent, 25);
  app.ui.answer({ id: app.ui.active.id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
  const menu = app.ui.ask({ title: 'Next' });
  const id = app.ui.active.id;
  pending.resolve();
  await tick();
  assert.match(frames.at(-1).notice, /Installed/);
  assert.equal(app.ui.active.id, id);
  app.ui.answer({ id });
  await menu;
});

test('channel preset, multiple protocols, masked input, discovery, test and save share one draft', async () => {
  const calls = [];
  const { app, current, choose, change } = fixture(async ({ op, ...data }) => {
    calls.push({ op, ...data });
    if (op === 'channels') return { channels: [], targets: [{ backend: 'codex' }] };
    if (op === 'channel-models') return { models: ['one', 'two'] };
    if (op === 'channel-test') return { ok: true, latencyMs: 15 };
    if (op === 'channel-save') return { channel: { id: 'demo' } };
    if (op !== 'channel-use') throw Error(op);
  });
  const run = channels(app);
  await tick();
  await choose('+ Add channel', 'add');
  const page = () => current().form;
  assert.ok(page().fields.find((f) => f.name === 'key').secret);
  await change('preset', { preset: 'OpenAI' });
  assert.equal(page().values.responses, 'https://api.openai.com/v1');
  await change(':save', { name: 'demo', note: 'draft' }, 'note');
  assert.match(page().error, /API key/);
  assert.equal(page().focus, 'note');
  assert.equal(page().first, 2);
  await change('fetch', { key: 'placeholder' });
  assert.equal(page().values.note, 'draft');
  await change('pick:1', { 'pick:1': true });
  await change('test');
  assert.match(page().message, /15 ms/);
  await change('assign', { assign: true });
  await change(':save', { 'use:codex': true });
  const saved = calls.find((m) => m.op === 'channel-save');
  assert.equal(saved.name, 'demo');
  assert.deepEqual(saved.models, ['two']);
  assert.deepEqual(Object.keys(saved.endpoints), ['openai', 'responses']);
  assert.deepEqual(calls.at(-2), { op: 'channel-use', channelId: 'demo', backend: 'codex', on: true });
  assert.equal(current().rows[current().selected].label, '+ Add channel');
  assert.equal(current().value, 'add');
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
});

test('a saved channel without a key prompts for a replacement before model discovery or save', async () => {
  const channel = { id: 'demo', name: 'demo', models: [], fits: [], uses: [], endpoints: { responses: 'https://example.org' }, hasKey: false };
  const calls = [];
  const { app, current, choose, change } = fixture(async ({ op }) => {
    calls.push(op);
    return { channels: [channel], targets: [] };
  });
  const run = channels(app);
  await tick();
  assert.equal(current().rows.find((row) => row.label === 'demo').detail, 'API key required');
  await choose('demo');
  await choose('Edit');
  assert.match(current().form.fields.find((row) => row.name === 'key').placeholder, /Required/);
  for (const action of ['fetch', ':save']) {
    await change(action);
    assert.match(current().form.error, /Enter an API key/);
  }
  assert.deepEqual(calls, ['channels']);
  const ended = assert.rejects(run, (e) => e === cancel);
  while (app.ui.active) {
    app.ui.answer({ id: app.ui.active.id, cancel: true });
    await tick();
  }
  await ended;
});

test('MCP transport changes keep the draft and do not submit hidden transport fields', async () => {
  let saved;
  const { app, current, change } = fixture(async (data) => (saved = data.runtime));
  const run = mcpForm(app);
  await tick();
  await change('transport', { name: 'docs', transport: 'streamable-http', command: 'old' });
  assert.ok(current().form.fields.some((f) => f.name === 'url'));
  assert.ok(!current().form.fields.some((f) => f.name === 'command'));
  await change(':save', { url: 'http://localhost:9999/mcp' });
  assert.equal(await run, 'docs');
  assert.deepEqual(saved.settings, {
    transport: 'streamable-http',
    url: 'http://localhost:9999/mcp',
    headers: undefined,
  });
});

test('cancel a job confirmation to resume the same page, without launching a job', async () => {
  const { app, change, current, choose, back } = fixture(async (data) => {
    if (data.op === 'path') return '/work';
    assert.equal(data.action, 'list');
    return { value: [] };
  });
  const run = jobs(app);
  await tick();
  await choose('+ Shell command');
  await change(':save', { name: 'demo', cmd: 'echo ok' }, 'cmd');
  await back();
  assert.equal(current().form.values.cmd, 'echo ok');
  assert.equal(current().form.focus, 'cmd');
  await back();
  assert.equal(current().selected, 0);
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
});

test('Hive lead, assignees, independent answers and per-host folders are sent from one page', async () => {
  let sent;
  const { app, change, current, choose } = fixture(async (data) => {
    if (data.op === 'room-list')
      return {
        host: 'home',
        agents: [
          { id: 'a', host: 'home' },
          { id: 'b', host: 'lab' },
        ],
        rooms: sent ? [{ id: 'r', members: ['a@home', 'b@lab'], tasks: [] }] : [],
      };
    if (data.op === 'path') return '/work';
    if (data.op === 'room-open') {
      sent = data;
      return { room: 'r' };
    }
    throw Error(data.op);
  });
  const run = hive(app);
  await tick();
  assert.deepEqual(current().hive.devices.map(d => d.agents.map(a => a.id)), [['a@home'], ['b@lab']]);
  app.ui.answer({ id: current().id, value: null });
  await tick();
  await change('with:b', { 'with:b': true, text: 'Build' });
  assert.ok(current().form.fields.some((f) => f.name === 'dir:lab'));
  const mode = current().form.fields.find(f => f.name === 'mode:b');
  assert.equal(mode.kind, 'choice');
  assert.deepEqual(mode.choices.map(c => c.value), ['default', 'bypassPermissions']);
  await change('workflow', { workflow: 'independent' });
  assert.ok(current().form.fields.some(f => f.label.includes('Everyone answers separately')));
  await change(':save', { 'dir:lab': '/remote', 'mode:b': 'bypassPermissions' });
  await choose('Confirm');
  assert.deepEqual(sent, {
    op: 'room-open',
    first: ['a'],
    agents: ['a', 'b'],
    text: 'Build',
    cwd: '/work',
    folders: { lab: '/remote' },
    modes: { a: 'default', b: 'bypassPermissions' },
    each: true,
  });
  app.ui.answer({ id: current().id, cancel: true });
  await tick();
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
});

test('back restores the identity and filter of a parent even when a row was inserted above it', async () => {
  const { app, current, choose } = fixture();
  const cursor = {};
  const list = ['A', 'B'].map((id) => ({ label: id, value: { id } }));
  const first = app.ui.choose('List', list, '', { cursor });
  await choose('B', 'b');
  await first;
  const next = app.ui.choose('List', [{ label: 'Added', value: { id: 'c' } }, ...list], '', { cursor });
  assert.equal(current().selected, 2);
  assert.equal(current().value, 'b');
  assert.equal(current().anchor, undefined);
  await choose('B');
  await next;
});

test('successful install and rescan return to the same action even when new actions precede it', async () => {
  const dsh = { id: 'acp:dsh', label: 'DSH', install: true };
  const { app, current, choose, frames } = fixture(async ({ op }) => {
    if (op === 'install') return { ok: true };
    if (op === 'list') return { backends: [{ ...dsh, installed: true }] };
    throw Error(op);
  });
  app.agents = [dsh];
  app.showRecent = () => {};
  const run = agents(app, dsh.id);
  await choose('Install');
  await choose('Confirm');
  assert.equal(frames.at(-1).progress.percent, 100);
  app.ui.answer({ id: app.ui.active.id });
  await tick();
  assert.equal(current().rows[current().selected].label, 'Update package');
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
});

test('agent maintenance confirms a single Host release and reports daemon and session progress', async () => {
  const codex = { id: 'codex', installed: true, label: 'Codex', uninstallTarget: '@openai/codex' };
  const { app, frames, choose, current } = fixture(async (m, _, report) => {
    if (m.op === 'backend-updates') {
      assert.equal(m.backend, 'codex');
      return { updates: [{ backend: 'codex', current: '1.0.0', latest: '1.2.0', available: true, canUpdate: true, source: 'managed' }] };
    }
    if (m.op === 'backend-update') {
      assert.equal(m.version, '1.2.0');
      report({ stage: 'synchronizing' });
      report({ stage: 'restoring' });
      return { ok: true };
    }
    if (m.op === 'list') return { backends: [codex] };
    throw Error(m.op);
  });
  app.agents = [codex];
  app.showRecent = () => {};
  const run = agents(app, 'codex');
  await choose('Update package');
  assert.match(JSON.stringify(current()), /1\.0\.0 → 1\.2\.0/);
  await choose('Confirm');
  assert.ok(frames.some(f => f.progress?.stage === 'Synchronizing daemon'));
  assert.ok(frames.some(f => f.progress?.stage === 'Restoring sessions'));
  assert.equal(frames.at(-1).progress.stage, 'Updated');
  app.ui.answer({ id: app.ui.active.id });
  await tick();
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
});

test('uninstall waits for the host and rescan, and reports rejection', async () => {
  for (const removed of [true, false]) {
    const pending = Promise.withResolvers();
    const agent = { id: 'acp:dsh', installed: true, label: 'DSH', uninstallTarget: 'managed' };
    const { app, frames, choose, current } = fixture(async (m) => {
      if (m.op === 'list') return { backends: [{ id: agent.id, label: agent.label, install: true }] };
      assert.deepEqual(m, { op: 'uninstall', backend: agent.id, target: 'managed' });
      return pending.promise;
    });
    app.agents = [agent];
    const run = agents(app, agent.id);
    await choose('Uninstall · managed');
    await choose('Confirm');
    const id = current().id;
    assert.equal(current().progress.stage, 'Uninstalling');
    if (removed) pending.resolve({ removed: true });
    else pending.reject(Error('Busy'));
    await tick();
    assert.equal(frames.at(-1).progress.stage, removed ? 'Uninstalled' : 'Uninstall failed');
    if (!removed) assert.equal(frames.at(-1).progress.detail, 'Busy');
    app.ui.answer({ id });
    await tick();
    app.ui.answer({ id: current().id, cancel: true });
    await assert.rejects(run, (e) => e === cancel);
  }
});

test('a shared Codex chat keeps its no-sandbox warning in the English permissions menu', async () => {
  const { app, current, back } = fixture(async () => ({
    modes: { options: [{ id: 'auto', label: '审批（无沙箱）', description: '无系统隔离' }] },
  }));
  app.key = 'codex/t';
  const run = app.input({ text: '/permissions', ticket: 1 });
  await tick();
  assert.equal(current().rows[0].label, 'Approval (no sandbox)');
  assert.match(current().rows[0].detail, /No system sandbox/);
  await back();
  await run;
});

test('effort picker shows English labels for shared sessions and sends the original level id', async () => {
  const levels = [
    ['low', '低'], ['medium', '中'], ['high', '高'], ['xhigh', '极高'],
    ['max', 'max'], ['ultra', '超高'], ['persistent', 'persistent'], ['special', 'Custom level'],
  ].map(([id, label]) => ({ id, label }));
  let selected = 'high';
  const { app, choose, current } = fixture(async (m) => {
    if (m.op === 'effort') selected = m.effort;
    return { effort: { current: selected, levels } };
  });
  app.key = 'codex/t';
  const run = app.input({ text: '/effort', ticket: 1 });
  await tick();
  assert.deepEqual(current().rows.map(r => r.label), [
    '  Low', '  Medium', '✓ High', '  Extra high', '  Max', '  Ultra', '  Persistent', '  Custom level',
  ]);
  assert.equal(current().selected, 2);
  assert.equal(current().rows[2].detail, '');
  await choose('  Extra high');
  await run;
  assert.equal(selected, 'xhigh');
});

test('effort control uses Host ids, preserves provider default and updates the footer', async () => {
  let level = 'high';
  const model = '["pua","model-a"]';
  const { app, choose, frames, current } = fixture(async (m) => {
    if (m.op === 'effort') {
      assert.equal(m.key, 'acp:dsh/t');
      level = m.effort;
      return {};
    }
    assert.equal(m.op, 'capabilities');
    return {
      effort: {
        current: level,
        levels: [
          { id: '', label: 'Provider default' },
          { id: 'high', label: 'High' },
        ],
      },
      models: { current: model, options: [{ id: model, label: 'model-a' }] },
    };
  });
  app.agent = 'acp:dsh';
  app.key = 'acp:dsh/t';
  app.log.metrics.effort = 'high';
  const run = app.input({ text: '/effort', ticket: 1 });
  await tick();
  assert.equal(current().rows[1].label, '✓ High');
  assert.equal(current().selected, 1);
  await choose('  Provider default');
  await run;
  assert.equal(level, '');
  assert.equal(frames.at(-1).head.model, 'model-a');
  assert.equal(frames.at(-1).head.effort, 'default');
  await app.input({ text: '/effort high', ticket: 2 });
  assert.equal(frames.at(-1).head.effort, 'high');
});

test('a DSH channel with no published levels can opt in per model without changing siblings', async () => {
  const id = 'acp:dsh';
  const model = '["pua","two"]';
  let saved, reloaded, level;
  const { app, current, change, frames } = fixture(async (m) => {
    if (m.op === 'capabilities')
      return {
        effort: reloaded ? { current: level, levels: [{ id: 'high' }] } : null,
        models: { current: model, options: [{ id: model, label: 'two' }] },
      };
    if (m.op === 'dsh-reload') {
      reloaded = m;
      return { key: m.key };
    }
    if (m.op === 'effort') {
      assert.ok(reloaded);
      level = m.effort;
      return {};
    }
    if (m.op === 'channels')
      return {
        channels: [
          {
            id: 'test',
            name: 'test',
            endpoints: { openai: 'https://example.org' },
            models: ['one', 'two'],
            uses: [id],
            dshEfforts: { one: ['low'] },
          },
        ],
        targets: [{ backend: id }],
        dshEffortLevels: ['low', 'high'],
      };
    assert.equal(m.op, 'channel-save');
    saved = m;
    return { channel: { id: 'test' } };
  });
  app.key = id + '/t';
  app.agent = id;
  app.log.instanceId = 'current';
  app.open = async ({ key }) => {
    assert.equal(key, app.key);
    app.caps = await app.call('capabilities');
  };
  app.agents = [{ id, installed: true, label: 'DSH', activeChannel: { id: 'test' } }];
  const run = app.input({ text: '/effort', ticket: 1 });
  await tick();
  assert.equal(current().form.focus, 'effortModel');
  assert.equal(current().form.values.effortModel, 'two');
  await change(':save', { 'effort:high:two': true });
  await run;
  assert.deepEqual(reloaded, { op: 'dsh-reload', key: app.key, instanceId: 'current', channelId: 'test' });
  assert.equal(frames.filter((f) => f.head).at(-1).head.effort, 'high');
  assert.equal(level, 'high');
  assert.deepEqual(saved.dshEfforts, { one: ['low'], two: ['high'] });
  assert.equal(saved.key, undefined);
});

test('bulk model selection preserves custom IDs and the chosen default, and tests chat', async () => {
  const calls = [];
  const channel = { id: 'relay', name: 'Relay', models: ['manual'], uses: [], endpoints: { openai: 'https://example.org' } };
  const { app, current, choose, change, back } = fixture(async (m) => {
    calls.push(m);
    if (m.op === 'channels') return { channels: [channel], targets: [] };
    if (m.op === 'channel-models') return { models: ['one', 'two', 'three'] };
    if (m.op === 'channel-test') return { ok: false, error: '404 Not Found' };
    if (m.op === 'channel-save') return { channel };
    throw Error(m.op);
  });
  const run = channels(app);
  await tick();
  await choose('Relay');
  assert.deepEqual(current().grid, ['manual']);
  await choose('Edit');
  await change('fetch');
  const page = () => current().form;
  assert.equal(page().fields.find((r) => r.name === 'allModels').label, 'Select all');
  assert.equal(page().fields.filter((r) => r.kind === 'check').length, 3);
  await change('allModels');
  assert.equal(page().values.models, 'manual, one, two, three');
  assert.equal(page().fields.find((r) => r.name === 'allModels').label, 'Clear all');
  await change('allModels');
  assert.equal(page().values.models, 'manual');
  await change('allModels');
  const options = () => page().fields.find((r) => r.name === 'primary').choices;
  const before = options();
  await change('primary', { primary: 'two' });
  assert.deepEqual(options(), before);
  await change('test');
  assert.equal(calls.at(-1).probe, 'chat');
  assert.equal(calls.at(-1).model, 'two');
  assert.match(page().error, /two.*404/);
  await change(':save');
  assert.deepEqual(calls.find((m) => m.op === 'channel-save').models, ['two', 'manual', 'one', 'three']);
  await Promise.all([assert.rejects(run, (e) => e === cancel), back()]);
});

test('channel assignments stay open, preserve filter and refresh bindings after going back', async () => {
  const uses = new Set();
  const snapshot = () => ({
    channels: [{ id: 'relay', name: 'Relay', models: ['one', 'two'], fits: ['codex', 'other'], uses: [...uses] }],
    targets: [],
  });
  const { app, current, choose, back } = fixture(async (m) => {
    if (m.op === 'channels') return snapshot();
    assert.equal(m.op, 'channel-use');
    if (m.on) uses.add(m.backend);
    else uses.delete(m.backend);
    return snapshot();
  });
  app.agents.push({ id: 'other', label: 'Other', installed: true });
  const run = channels(app);
  await tick();
  await choose('Relay');
  await choose('Assign to agent');
  await choose('Other', 'o');
  assert.equal(current().selected, 1);
  assert.equal(current().value, 'o');
  assert.equal(current().rows[1].detail, '✓');
  await choose('Codex');
  assert.deepEqual(current().rows.map((r) => r.detail), ['✓', '✓']);
  await back();
  assert.equal(current().rows[current().selected].label, 'Assign to agent');
  await choose('Assign to agent');
  await choose('Other');
  assert.deepEqual([...uses], ['codex']);
  await back();
  await back();
  assert.equal(current().rows[1].detail, 'codex');
  await Promise.all([assert.rejects(run, (e) => e === cancel), back()]);
});

test('Hive opens the selected room by ID, with remote members and task activity', async () => {
  const room = { id: 'r', title: 'Review', members: ['codex@peer'],
    seats: [{ id: 'agent1', name: 'Reviewer' }],
    tasks: [{ title: 'Read changes', state: 'doing', who: 'agent1' }] };
  const { app, current, answer, back } = fixture(async () => ({
    host: 'local', agents: [{ id: 'codex@peer', agent: 'codex', host: 'peer', on: 'qh01', label: 'Codex' }],
    rooms: [room],
  }));
  const run = hive(app);
  await tick();
  assert.equal(current().hive.devices[1].name, 'qh01');
  assert.deepEqual(current().rows[1].working, ['codex@peer']);
  assert.deepEqual(current().hive.activity, [{ room: 'Review', state: 'doing', by: 'Reviewer', task: 'Read changes' }]);
  await answer({ value: 'r', filter: 'rev' });
  assert.equal(current().title, 'Review');
  await back();
  assert.equal(current().selected, 1);
  assert.equal(current().value, 'rev');
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, e => e === cancel);
});

test('Hive shows a relay separately until the user links it, then offers the remote agents by alias', async () => {
  let linked = false;
  const { app, current, choose, back } = fixture(async ({ op, action, alias }) => {
    if (op === 'hosts') {
      if (action === 'list') return { hosts: [{ alias: 'lab', linked }] };
      assert.equal(action, 'link');
      assert.equal(alias, 'lab');
      linked = true;
      return {};
    }
    assert.equal(op, 'room-list');
    const agents = [{ id: 'codex', label: 'Codex' }];
    if (linked) agents.push({ id: 'codex@peer', host: 'peer', on: 'long-host-name', agent: 'codex', label: 'Codex' });
    return { host: 'local', agents, rooms: [] };
  });
  app.link.alias = '';
  app.link.info = { hostname: 'home' };
  app.links.set('', app.link);
  app.links.set('lab', { alias: 'lab', call: async () => ({ host: 'peer' }) });
  const run = hive(app);
  await tick();
  assert.equal(current().hive.devices[1].ssh, true);
  await choose('+ New room');
  assert.ok(!current().form.fields.some(f => f.name === 'with:codex@peer'));
  await back();
  await choose('Link lab to Hive');
  assert.equal(linked, false);
  await choose('Confirm');
  assert.deepEqual(current().hive.devices.map(d => d.name), ['home', 'lab']);
  assert.equal(current().hive.devices[1].agents[0].id, 'codex@peer');
  assert.ok(!current().rows.some(r => r.label === 'Link lab to Hive'));
  await choose('+ New room');
  assert.equal(current().form.fields.find(f => f.name === 'with:codex@peer').label, 'Codex · lab');
  await back();
  app.ui.answer({ id: current().id, cancel: true });
  await assert.rejects(run, e => e === cancel);
});

test('room options rename in place and return to Hive only after confirmed deletion', async () => {
  const r = { id:'r', title:'Test', members:[], seats:[], tasks:[] };
  let deleted = false;
  const { app, current, answer, choose, back } = fixture(async ({op,room,title}) => {
    if (op === 'room-list') return { host:'local', agents:[], rooms:deleted ? [] : [r] };
    assert.equal(room, 'r');
    if (op === 'room-rename') r.title = title;
    else { assert.equal(op, 'room-delete'); deleted = true; }
  });
  const run = hive(app);
  await tick();
  await answer({value:'r'});
  await choose('Rename room');
  assert.equal(current().value, 'Test');
  await answer({text:'Revised'});
  assert.equal(current().title,'Revised');
  await choose('Delete room');
  await choose('Cancel');
  assert.equal(deleted,false);
  await choose('Delete room');
  await choose('Confirm');
  assert.equal(deleted,true);
  assert.ok(current().hive);
  assert.equal(current().selected,0);
  await Promise.all([assert.rejects(run, e => e === cancel), back()]);
});

test('Hive reports an outdated Host without leaving the selected room', async () => {
  const room = { id: 'r', title: 'Local', members: [], seats: [], tasks: [] };
  const { app, current, answer, choose, back } = fixture(async ({ op }) => {
    if (op === 'room-list') return { host: 'local', agents: [], rooms: [room] };
    throw Object.assign(Error('unknown op ' + op), { code: 'unknown-op' });
  });
  const run = hive(app);
  await tick();
  await answer({ value: 'r' });
  for (const action of ['Rename room', 'Delete room']) {
    await choose(action);
    if (action === 'Rename room') await answer({ text: 'New name' });
    else await choose('Confirm');
    assert.equal(current().title, 'Host update required');
    await back();
    assert.equal(current().title, 'Local');
  }
  await back();
  await Promise.all([assert.rejects(run, e => e === cancel), back()]);
});

test('Hive asks before persistent peers access, keeps existing grants, and selects remote Codex modes', async () => {
  const writes = [];
  const { app, answer, back, current, change, choose } = fixture(async data => {
    if (data.op === 'room-list') return { host: 'here', agents: [
      { id: 'acp:dsh', label: 'DSH', needsPeers: true },
      { id: 'codex@remote', agent: 'codex', host: 'remote', on: 'Other' },
    ], rooms: [] };
    if (data.op === 'mcp-access') return { servers: [
      { name: 'peers', available: true, version: 'v', agents: ['claude'], shared: false },
    ] };
    if (data.op === 'path') return '/work';
    writes.push(data);
    if (data.op === 'room-open') throw Error('Test end');
  });
  const run = hive(app);
  await tick();
  await answer({ value: null });
  await change('with:codex@remote', { 'with:codex@remote': true, text: 'Test' });
  const mode = current().form.fields.find(f => f.name === 'mode:codex@remote');
  assert.deepEqual(mode.choices.map(c => c.value), ['auto', 'read-only', 'full-access']);
  for (const choice of ['Cancel', 'Confirm']) {
    await change(':save', { 'mode:codex@remote': 'read-only' });
    await choose('Confirm');
    assert.equal(current().title, 'Grant persistent peers access?');
    assert.equal(writes.length, 0);
    await choose(choice);
  }
  assert.deepEqual(writes[0], { op: 'mcp-access-set', name: 'peers', version: 'v', agents: ['claude', 'acp:dsh'], shared: false });
  assert.equal(writes[1].each, false);
  assert.equal(writes[1].modes['codex@remote'], 'read-only');
  await back();
  await Promise.all([assert.rejects(run, e => e === cancel), back()]);
});

test('A background Hive link must match the selected device before asking for MCP access', async () => {
  const { prepareHiveAccess } = await import('../agent-host/lib/tui/hive-permissions.js');
  const { app, choose } = fixture(async () => assert.fail('unexpected request'));
  const calls = [];
  app.connection = async alias => ({ alias, call({ op }) {
    calls.push(op);
    if (op === 'hosts') return { hosts: [{ alias: 'lab', linked: true }] };
    if (op === 'room-list') return { host: 'other' };
    assert.fail(op);
  } });
  const run = prepareHiveAccess(app, 'local', [{ host: 'target', on: 'Remote', agent: 'acp:dsh', needsPeers: true }]);
  await tick();
  await Promise.all([assert.rejects(run, /lab is not Remote/), choose('lab')]);
  assert.deepEqual(calls, ['hosts', 'room-list']);
});
