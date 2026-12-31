import assert from 'node:assert/strict';
import { test } from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { App } from '../agent-host/lib/tui/app.js';
import { connect } from '../agent-host/lib/tui/link.js';
import { installation } from '../agent-host/lib/tui/installation.js';
import { agents, channels, login } from '../agent-host/lib/tui/manage.js';
import { mcpForm } from '../agent-host/lib/tui/provider-tools.js';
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

test('the MCP guidance opens PUA management even when the agent has a native /mcp command', async () => {
  const { app, current, back } = fixture();
  app.caps = { commands: [{ name: 'mcp' }] };
  const run = app.input({ text: '/pua:mcp', ticket: 1 });
  await tick();
  assert.equal(current().title, 'Connectors and MCP');
  assert.deepEqual(current().rows.map(row => row.label), ['Servers and agent access', '+ Add MCP server', 'Official connectors']);
  await back();
  await run;
});

test('remote Antigravity login opens and copies the original URL locally and submits to the same login', async t => {
  const { SSH_TTY, TMUX } = process.env;
  t.after(() => {
    for (const [key, value] of Object.entries({ SSH_TTY, TMUX })) {
      if (value === undefined) delete process.env[key];
      else process.env[key] = value;
    }
  });
  process.env.SSH_TTY = '/dev/pts/1';
  delete process.env.TMUX;
  const url = 'https://accounts.google.com/o/oauth2/auth?scope=https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fuserinfo.profile+openid&state=sample%2Bstate';
  const requests = [];
  const { app, frames, current, choose, answer, back } = fixture(async request => {
    requests.push(request);
    return request.action === 'submit' ? { state: 'success' } : { state: 'waiting', loginId: 'flow', url, input: 'code' };
  });
  const opened = [];
  app.external = async link => { opened.push(link); };
  const run = login(app, 'agy').catch(e => e);
  await tick();
  assert.equal(current().detail, 'https://accounts.google.com');
  await choose('Open in browser', 'browser');
  assert.deepEqual(opened, [url]);
  assert.equal(current().rows[current().selected].label, 'Submit code');
  assert.equal(current().value, '');
  await choose('Copy login URL');
  assert.deepEqual(frames.filter(f => f.terminalCopy).map(f => f.terminalCopy), [url]);
  assert.equal(requests.length, 1);
  await choose('Submit code');
  assert.equal(current().secret, true);
  await answer({ text: 'example' });
  assert.deepEqual(requests[1], { op: 'auth', backend: 'agy', action: 'submit', loginId: 'flow', code: 'example' });
  assert.ok(!current().rows.some(row => row.label === 'Copy login URL'));
  await back();
  assert.equal(await run, cancel);
});

test('login waits for an HTTPS link and keeps device login available if the local opener fails', async () => {
  const states = [
    { state: 'starting' },
    { state: 'waiting', url: 'file:///tmp/untrusted' },
    { state: 'waiting', url: 'https://auth.openai.com/codex/device', code: 'ABCD-1234' },
    { state: 'cancelled' },
  ];
  const { app, current, choose, back } = fixture(async () => states.shift());
  app.external = async () => { throw Error('private launcher arguments'); };
  const run = login(app).catch(e => e);
  await tick();
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(current().rows.map(row => row.label), ['Check again', 'Cancel login']);
    await choose('Check again');
  }
  await choose('Open in browser');
  assert.match(current().detail, /ABCD-1234/);
  assert.doesNotMatch(current().detail, /private launcher/);
  assert.equal(current().rows[current().selected].label, 'Copy login URL');
  assert.ok(!current().rows.some(row => row.label === 'Submit code'));
  await choose('Cancel login');
  await back();
  assert.equal(await run, cancel);
});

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
      if (message.op === 'info' || message.op === 'host-watch') return frame({ id: message.id, ok: true, result: {} });
      requests.push(message);
    }
    close() {}
  };
  const link = await connect('', { url: 'http://localhost', token: '' });
  const progress = [],
    chat = [];
  const watching = link.call({ op: 'watch', key: 'session' }, (e) => chat.push(e));
  frame({ id: requests[0].id, ok: true, result: { attached: true } });
  const job = link.call({ op: 'install', backend: 'dsh' }, undefined, (e) => progress.push(e.stage));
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
  app.agents = [{ id: 'dsh', label: 'DSH', install: true }];
  const run = agents(app, 'dsh');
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

test('agent menu separates installed and available agents from actions', async () => {
  const { app, current, back } = fixture();
  app.agents.push({ id: 'dsh', label: 'DSH', installed: false });
  const run = agents(app);
  const done = assert.rejects(run, e => e === cancel);
  await tick();
  assert.deepEqual(current().rows.map(r => r.group ?? 0), [0, 0, 1, 1, 1]);
  assert.equal(current().rows[2].label, 'Check for updates');
  await back();
  await done;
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
  assert.ok(current().rows.every(r => r.group === undefined));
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

test('successful installation replaces Install with maintenance actions after a rescan', async () => {
  const dsh = { id: 'dsh', label: 'DSH', install: true };
  const { app, current, choose, frames } = fixture(async ({ op }) => {
    if (op === 'install') return { ok: true };
    if (op === 'list') return { backends: [{ id:dsh.id, label:dsh.label, installed:true }] };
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
  assert.ok(current().rows.some(row => row.label === 'Check for updates'));
  assert.ok(!current().rows.some(row => row.label === 'Install'));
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
  await choose('Check for updates');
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

test('reload finishes once before a slow RPC reply or rescan, even if refresh fails', async () => {
  const reply = Promise.withResolvers();
  const scan = Promise.withResolvers();
  const { app, frames, choose } = fixture(async ({ op }, _, report) => {
    if (op === 'list') return scan.promise;
    assert.equal(op, 'backend-reload');
    report({ stage: 'restoring' });
    report({ stage: 'finished', ok: true, durationMs: 11400 });
    return reply.promise;
  });
  const run = agents(app, 'codex');
  await choose('Reload runtime');
  await choose('Confirm');
  const done = frames.at(-1).progress;
  assert.equal(done.stage, 'Reloaded');
  assert.equal(done.durationMs, 11400);
  reply.resolve({ ok: true });
  await tick();
  scan.reject(Error('slow network'));
  await tick();
  assert.match(frames.at(-1).notice, /Refresh failed.*slow network/);
  assert.deepEqual(frames.filter(f => f.progress?.done).map(f => f.progress), [done]);
  app.ui.answer({ id: app.ui.active.id });
  await tick();
  app.ui.answer({ id: app.ui.active.id, cancel: true });
  await assert.rejects(run, (e) => e === cancel);
});

test('uninstall waits for the host and reports rejection', async () => {
  for (const removed of [true, false]) {
    const pending = Promise.withResolvers();
    const agent = { id: 'dsh', installed: true, label: 'DSH', uninstallTarget: 'managed' };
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
    assert.equal(frames.findLast(f => f.progress).progress.stage, removed ? 'Uninstalled' : 'Uninstall failed');
    if (!removed) assert.equal(frames.findLast(f => f.progress).progress.detail, 'Busy');
    app.ui.answer({ id });
    await tick();
    app.ui.answer({ id: current().id, cancel: true });
    await assert.rejects(run, (e) => e === cancel);
  }
});

test('a shared Codex chat keeps its no-sandbox warning in the English permissions menu', async () => {
  const { app, current, back } = fixture(async () => ({
    modes: { current: 'custom', options: [{ id: 'auto', label: 'Approval (no sandbox)', description: 'Ask to approve commands and edits. No system sandbox' }] },
  }));
  app.key = 'codex/t';
  const run = app.input({ text: '/permissions', ticket: 1 });
  await tick();
  assert.equal(current().detail, 'Current mode: Custom');
  assert.equal(current().rows[0].label, 'Approval (no sandbox)');
  assert.match(current().rows[0].detail, /No system sandbox/);
  await back();
  await run;
});

test('permissions focus and mark only the active Host mode, retaining its warning and id', async () => {
  let mode = 'full-access';
  const options = ['read-only', 'auto', 'full-access', 'plan'].map(id => ({ id }));
  const { app, current, choose, back } = fixture(async request => {
    if (request.op === 'mode') mode = request.mode;
    return { modes: { current: mode, options } };
  });
  app.key = 'codex/t';
  const run = app.input({ text: '/permissions', ticket: 1 });
  await tick();
  assert.equal(current().selected, 2);
  assert.deepEqual(current().rows.map(r => r.label), ['  Read only', '  Default', '✓ Full access', '  Plan']);
  assert.match(current().rows[2].detail, /Disable sandbox and approvals/);
  await choose('  Default');
  await run;
  assert.equal(mode, 'auto');
  const again = app.input({ text: '/permissions', ticket: 2 });
  await tick();
  assert.equal(current().selected, 1);
  assert.equal(current().rows[1].label, '✓ Default');
  assert.equal(current().rows[2].label, '  Full access');
  await back();
  await again;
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
    ' Low', ' Medium', ' High', ' Extra high', ' Max', ' Ultra', ' Persistent', ' Custom level',
  ]);
  assert.equal(current().selected, 2);
  assert.equal(current().rows[2].detail, '');
  await choose(' Extra high');
  await run;
  assert.equal(selected, 'xhigh');
});

test('effort control uses Host ids, preserves provider default and updates the footer', async () => {
  let level = 'high';
  const model = '["pua","model-a"]';
  const { app, choose, frames, current } = fixture(async (m) => {
    if (m.op === 'effort') {
      assert.equal(m.key, 'dsh/t');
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
  app.agent = 'dsh';
  app.key = 'dsh/t';
  app.log.metrics.effort = 'high';
  const run = app.input({ text: '/effort', ticket: 1 });
  await tick();
  assert.equal(current().rows[1].label, ' High');
  assert.equal(current().selected, 1);
  await choose(' Provider default');
  await run;
  assert.equal(level, '');
  assert.equal(frames.at(-1).head.model, 'model-a');
  assert.equal(frames.at(-1).head.effort, 'default');
  await app.input({ text: '/effort high', ticket: 2 });
  assert.equal(frames.at(-1).head.effort, 'high');
});

test('DSH effort uses declared levels for the active model without entering the channel editor', async () => {
  const id = 'dsh';
  const model = '["pua","two"]';
  let saved, reloaded, level;
  const { app, current, choose, frames } = fixture(async (m) => {
    if (m.op === 'capabilities')
      return {
        effort: reloaded ? { current: level, levels: [{ id: 'high' }] } : null,
        models: { current: model, options: [{ id: model, label: 'two' }] },
      };
    if (m.op === 'session-reload') {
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
            channelEfforts: { one: ['low'], two: ['high'] },
          },
        ],
        targets: [{ backend: id }],
        channelEffortLevels: ['low', 'high'],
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
  app.agents = [{ id, installed: true, label: 'DSH', features: { channelEffortLevels: ['high'] }, activeChannel: { id: 'test' } }];
  const run = app.input({ text: '/effort', ticket: 1 });
  await tick();
  assert.equal(current().title, 'Thinking effort');
  await choose(' High');
  await run;
  assert.deepEqual(reloaded, { op: 'session-reload', key: app.key, instanceId: 'current', channelId: 'test' });
  assert.equal(frames.filter((f) => f.head).at(-1).head.effort, 'high');
  assert.equal(level, 'high');
  assert.equal(saved, undefined);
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
  assert.deepEqual(current().rows.map(r => r.group ?? 0), [0, 1, 1]);
  assert.equal(current().rows[1].label, '+ Add channel');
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
  app.agents.push({ id: 'other', label: 'Other', installed: true, features: {channelBinding: true} });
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
  assert.equal(current().rows[0].detail, 'codex');
  await Promise.all([assert.rejects(run, (e) => e === cancel), back()]);
});

test('model picker marks the Host model by id even with an effort action and an unlisted model', async () => {
  const options = [{ id: 'first', label: 'First', description: '模型描述' }, { model: 'second', name: 'Second', description: 'Coding' }];
  let model = 'second';
  const { app, current, choose, back } = fixture(async m => {
    if (m.op === 'model') model = m.model;
    return { models: { current: model, options }, effort: { current: 'high', levels: ['high'] } };
  });
  app.key = 'codex/t';
  const run = app.command('model');
  await tick();
  assert.equal(current().selected, 2);
  assert.deepEqual(current().rows.map(r => r.group ?? 0), [0, 1, 1]);
  assert.deepEqual(current().rows.map(r => r.label), ['  Thinking effort', '  First', '✓ Second']);
  assert.equal(current().rows[1].detail, '');
  assert.equal(current().rows[2].detail, 'Coding');
  await choose('  First');
  assert.equal(current().title, 'model');
  assert.equal(current().rows[current().selected].label, '✓ First');
  await choose('  Thinking effort');
  assert.equal(current().title, 'effort');
  await back();
  assert.equal(current().title, 'model');
  await choose('  Thinking effort');
  await choose(' High');
  await run;
  assert.equal(model, 'first');
  model = 'unlisted';
  const again = app.command('model');
  await tick();
  assert.equal(current().detail, 'Current model: unlisted');
  assert.ok(current().rows.every(r => !r.label.includes('✓')));
  await Promise.all([assert.rejects(again, e => e === cancel), back()]);
});

for (const via of ['new', '/new']) test(via + ' keeps the previous chat until workspace, model and model-specific effort are confirmed', async () => {
  const calls = [];
  let model = 'first';
  const caps = () => ({
    models: { current: model, options: ['first', 'second'] },
    effort: { current: 'low', defaultEffort: 'high', levels: ['low', model === 'first' ? 'medium' : 'high'] },
  });
  const { app, current, choose, answer, back } = fixture(async m => {
    calls.push(m);
    switch (m.op) {
      case 'preferences': return { pins: ['/pinned'], recent: ['/home/me/src'] };
      case 'path': return m.cwd;
      case 'open': return { key: 'candidate', cwd: m.target.cwd, instanceId: 'v', capabilities: caps() };
      case 'model': model = m.model; return {};
      case 'capabilities': return caps();
      case 'effort': case 'release-idle': return {};
      default: throw Error(m.op);
    }
  });
  app.link.info = { home: '/home/me', shell: '/home/me/src' };
  app.key = 'prior';
  app.open = async target => { app.key = target.key; };
  app.header = () => {};
  const start = () => app.input(via === 'new' ? { action: 'quick', name: via } : { text: via, ticket: 1 });
  let run = start();
  await tick();
  assert.equal(current().chatStep, 1);
  const context = { host: 'lab', agent: 'Codex' };
  assert.deepEqual(current().chatContext, context);
  assert.deepEqual(current().rows.map(r => [r.chatIcon, r.detail]), [
    ['pin', 'Pinned'], ['folder', 'Recent'], ['folder', 'Home'],
    ['browse', ''], ['edit', ''], ['shell', '~/src'],
  ]);
  assert.equal(current().selected, 1);
  await answer({ index: 1, shortcut: 'p' });
  assert.deepEqual(calls.at(-2).changes, { folder: '/home/me/src', pinned: true });
  await choose('~/src');
  assert.equal(current().chatStep, 2);
  assert.deepEqual(current().chatContext, { ...context, workspace: '~/src' });
  await choose('second');
  assert.equal(current().chatStep, 3);
  assert.deepEqual(current().chatContext, { ...context, workspace: '~/src', model: 'second' });
  assert.equal(current().rows[current().selected].label, 'Low');
  assert.ok(current().rows.some(r => r.label === 'High' && r.detail === 'Default'));
  assert.equal(app.key, 'prior');
  await back();
  assert.equal(current().rows[current().selected].label, 'second');
  await back();
  await choose('~/src');
  assert.equal(calls.filter(c => c.op === 'open').length, 1);
  await back();
  await back();
  await run;
  assert.equal(app.key, 'prior');
  assert.deepEqual(calls.at(-1), { op: 'release-idle', key: 'candidate', instanceId: 'v', ifUnused: true });
  run = start();
  await tick();
  await choose('~/src');
  await choose('second');
  await choose('High');
  await run;
  assert.equal(app.key, 'candidate');
  assert.deepEqual(calls.at(-1), { op: 'effort', key: 'candidate', effort: 'high' });
  assert.equal(calls.some(c => c.op === 'submit'), false);
});

test('new chat follows a reported default without writing an effort override and leaves unknown defaults implicit', async () => {
  const effort = { current: null, levels: [{ id: 'low' }, { id: 'high' }] };
  const { app, current, choose } = fixture(async m => {
    if (m.op === 'preferences') return { pins: [], recent: [] };
    if (m.op === 'path') return m.cwd;
    if (m.op === 'open') return { key: 'candidate', cwd: m.target.cwd, capabilities: { effort } };
    assert.fail(m.op);
  });
  app.link.info = { home: '/home/me', shell: '/home/me' };
  app.header = () => {};
  app.open = async target => { app.key = target.key; };
  for (const [defaultEffort, label] of [[undefined, 'Provider default'], ['high', 'High']]) {
    effort.defaultEffort = defaultEffort;
    app.key = 'prior';
    const run = app.input({ action: 'quick', name: 'new' });
    await tick();
    await choose('~');
    const { rows, selected } = current();
    assert.equal(rows[selected].label, label);
    assert.equal(rows[selected].detail, defaultEffort ? 'Default' : '');
    await choose(label);
    await run;
    assert.equal(app.key, 'candidate');
  }
});

test('first install menu keeps latest, verified and user selected versions separate', async () => {
  const agent = { id: 'sample', label: 'Sample', install: { version: 'latest' }, versioned: true, verifiedVersion: '1.2.0' };
  const calls = [];
  const { app, current, choose, back } = fixture(async m => {
    calls.push(m);
    return m.op === 'list' ? { backends: [agent] } : { ok: true };
  });
  app.agents = [agent];
  app.showRecent = () => {};
  const run = agents(app, agent.id);
  assert.deepEqual(current().rows.map(r => r.label).slice(-3), [
    'Install latest', 'Install verified · 1.2.0', 'Install specific version',
  ]);
  await choose('Install verified · 1.2.0');
  assert.match(current().detail, /1\.2\.0/);
  assert.equal(calls.length, 0);
  await choose('Confirm');
  assert.deepEqual(calls[0], { op: 'backend-update', backend: 'sample', version: '1.2.0', verified: true });
  app.ui.answer({ id: app.ui.active.id });
  await tick();
  await Promise.all([assert.rejects(run, e => e === cancel), back()]);
});

test('standalone Codex offers release selection alongside updates and marks the installed version', async () => {
  const { app, current, choose, back } = fixture(async ({ op, backend }) => {
    assert.equal(op, 'backend-versions');
    assert.equal(backend, 'codex');
    return { current: '0.179.0', latest: '0.180.0', versions: ['0.180.0', '0.179.0', '0.178.0'] };
  });
  Object.assign(app.agents[0], { enabled: true, versioned: true });
  app.link.updates = new Map([['codex', { source: 'external', current: '0.179.0' }]]);
  const run = agents(app, 'codex');
  assert.match(current().detail, /External installation/);
  await choose('Install specific version');
  assert.deepEqual(current().rows.map(r => r.label), ['  0.180.0', '✓ 0.179.0', '  0.178.0']);
  await back();
  await Promise.all([assert.rejects(run, e => e === cancel), back()]);
});

test('agent channel binding only offers compatible channels and uses the chosen agent', async () => {
  const requests = [];
  const { app, current, choose } = fixture(async m => {
    if (m.op === 'channels') return {
      targets: [{ backend: 'other', active: 'old', mode: 'one' }],
      channels: [
        { id: 'old', name: 'Old', fits: [], uses: ['other'] },
        { id: 'new', name: 'New', fits: ['other'], uses: [] },
        { id: 'skip', name: 'Incompatible', fits: ['codex'], uses: [] },
      ],
    };
    requests.push(m);
  });
  app.agents.push({ id: 'other', label: 'Other', installed: true, features: {channelBinding: true} });
  const run = agents(app, 'other');
  assert.ok(!current().rows.some(row => row.label === 'New chat'));
  await choose('Channel binding');
  assert.deepEqual(current().rows.map(r => r.label), ['  Official login', '✓ Old', '  New']);
  assert.equal(current().selected, 1);
  await choose('  New');
  await run;
  assert.deepEqual(requests, [{ op: 'channel-use', backend: 'other', channelId: 'new', on: true }]);
  assert.equal(app.agent, 'codex');
  const reset = agents(app, 'other');
  await choose('Channel binding');
  await choose('  Official login');
  await reset;
  assert.deepEqual(requests[1], { op: 'channel-use', backend: 'other', channelId: null, on: false });
});

test('host management scopes live sessions to the active host and toggles background links locally', async () => {
  const changes = [];
  let linked = false;
  const { app, current, choose, back } = fixture(async m => {
    assert.equal(m.op, 'settings');
    return { maxLive: 6, idleMinutes: 10 };
  });
  app.connection = async alias => {
    assert.equal(alias, '');
    return { call: async m => {
      if (m.op === 'devices') return { devices: [] };
      if (m.action === 'list') return { hosts: [{ alias: 'lab' }, { alias: 'other', linked, saved: true }] };
      changes.push(m);
      linked = m.action === 'link';
    } };
  };
  const setup = app.command('hosts');
  await tick();
  assert.equal(current().selected, 1);
  assert.deepEqual(current().rows.slice(-2).map(row => row.group), [1, 1]);
  await choose('✓ lab');
  assert.ok(current().rows.some(r => r.label === 'Close live sessions'));
  await choose('Session limits');
  assert.equal(current().title, 'Host session limits · lab');
  assert.equal(current().form.values.max, '6');
  await back();
  await back();
  await choose('other');
  assert.deepEqual(current().rows.map(r => r.label), ['Connect', '  Keep Hive connected', 'Remove saved alias']);
  await choose('  Keep Hive connected');
  await choose('Confirm');
  await setup;
  const unlink = app.command('hosts', 'other');
  await tick();
  await choose('✓ Keep Hive connected');
  await choose('Confirm');
  await unlink;
  assert.deepEqual(changes, ['link', 'unlink'].map(action => ({ op: 'hosts', action, alias: 'other' })));
  assert.equal(app.host, 'lab');
});

test('agent command changes update slash suggestions alone, route collisions and clear stale entries', async () => {
  let receive;
  const submitted = [];
  const { app, frames } = fixture(async (message, watch) => {
    if (message.op === 'watch') {
      receive = watch;
      watch({ key: 'codex/t', backendId: 'codex', sessionId: 't', events: [], capabilities: { commands: [{ name: 'fast', active: true }] } });
      return;
    }
    if (message.op === 'commands') return { commands: [] };
    assert.equal(message.op, 'submit');
    submitted.push(message.input.text);
    return submitted.length === 1 ? { accepted: true } : { accepted: false, reason: 'Unknown agent command.' };
  });
  await app.open({ key: 'codex/t' });
  const change = commands => receive({ events: [{ type: 'commands.changed', commands }] });
  const states = () => frames.findLast(f => f.head).head.commandStates;
  assert.deepEqual(states(), { Fast: true });
  change([{ name: 'fast', active: false }, { name: '/ultrafast', active: true }]);
  assert.deepEqual(states(), { Fast: false, Ultrafast: true });
  const native = () => frames.findLast(f => f.commands).commands.filter(([name]) => name.startsWith('agent:'));
  change([{ name: 'status', invocation: 'agent:status', argumentHint: '<task>' }]);
  assert.deepEqual(states(), {});
  assert.deepEqual(native(), [['agent:status', '<task>', 'codex']]);
  await app.input({ text: '/agent:status abc', ticket: 1 });
  change([]);
  assert.deepEqual(native(), []);
  await app.input({ text: '/agent:status abc', ticket: 2 });
  assert.deepEqual(submitted, ['/agent:status abc', '/agent:status abc']);
  assert.ok(frames.some(f => f.rejected === 2));
});

test('native commands use submit, with English descriptions and no PUA service tier action', async () => {
  const sent = [];
  const { app, frames } = fixture(async message => {
    assert.equal(message.op, 'submit');
    sent.push(message.input.text);
    return { accepted: true };
  });
  app.key = 'codex/t';
  app.caps = { commands: [
    { name: 'review', description: '审查未提交改动' },
    { name: '$review', description: 'Review skill' },
    { name: 'fast', argumentHint: '[on|off]', description: '开启 Fast' },
    { name: 'custom', description: '中文说明', argumentHint: '输入参数' },
  ] };
  app.header();
  const rows = frames.findLast(f => f.commands).commands;
  assert.doesNotMatch(JSON.stringify(rows), /\p{Script=Han}/u);
  assert.match(new Map(rows).get('review'), /Review working changes/);
  assert.match(new Map(rows).get('fast'), /^\[on\|off\]/);
  assert.equal(rows.filter(([name]) => name === 'fast').length, 1);
  await app.input({ text: '/fast on', ticket: 1 });
  await app.input({ text: '/agent:fast off', ticket: 2 });
  assert.equal(new Map(rows).get('$review'), 'Codex · Review skill');
  await app.input({ text: 'Use $review here', ticket: 3 });
  assert.deepEqual(sent, ['/fast on', '/agent:fast off', 'Use $review here']);
});

test('DSH effort never opens a channel editor for a model without published levels', async () => {
  const { app, frames } = fixture(async m => {
    if (m.op === 'capabilities') return { models: { current: 'test', options: [{id:'test',label:'test'}] } };
    assert.equal(m.op,'channels');
    return { channels: [{ id:'test', models:['test'] }], channelEffortLevels:['high'] };
  });
  app.agent = 'dsh';
  app.key = 'dsh/t';
  app.agents = [{ id: app.agent, installed:true, label:'DSH', features:{channelEffortLevels:['high']}, activeChannel:{id:'test'} }];
  await app.input({ text:'/effort',ticket:1 });
  assert.ok(!frames.some(frame => frame.menu?.form));
  assert.match(JSON.stringify(frames), /No effort levels declared/);
});

test('Host network edits target the selected Host and test only the saved route', async () => {
  const calls = [];
  const { app, current, change, back } = fixture(async m => {
    calls.push(m);
    return {settings:{mode:'auto'},status:{mode:'auto',proxy:false},checks:[
      {name:'Codex',result:'HTTP 200',ms:45},
      {name:'Antigravity',result:'Timeout',ms:8000},
    ]};
  });
  const { hostNetwork } = await import('../agent-host/lib/tui/network.js');
  const run = hostNetwork(app);
  await tick();
  assert.equal(current().form.values.mode,'auto');
  await change('mode', {mode:'manual'});
  assert.ok(current().form.fields.some(row => row.name === 'httpProxy'));
  await change('test',{httpProxy:'http://localhost:7890'});
  assert.deepEqual(current().view.text.split('\n'), [
    '| Service | Result | Latency |',
    '| --- | --- | --- |',
    '| Codex | HTTP 200 | 45 ms |',
    '| Antigravity | Timeout | 8000 ms |',
  ]);
  assert.deepEqual(calls[1],{op:'network',action:'test'});
  await back();
  await change(':save');
  await run;
  assert.equal(calls[2].action,'apply');
  assert.equal(calls[2].settings.httpProxy,'http://localhost:7890');
});

test('Host name in Settings edits the selected Host and leaves the SSH alias intact', async () => {
  const changes = [];
  const { app, current, choose, change } = fixture(async m => changes.push(m));
  app.link.snapshot = { hostName: 'Remote', hostname: 'node42' };
  const setup = app.command('settings');
  await tick();
  await choose('  Host name');
  assert.equal(current().form.values.name, 'Remote');
  await change(':save', { name: '新名称' });
  await setup;
  assert.deepEqual(changes, [{ op: 'host-name', name: '新名称' }]);
  assert.equal(app.link.alias, 'lab');
});

async function openCatalog(t, request) {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const ui = fixture(request);
  ui.app.agents[0].features = { nativePlugins: [{ id:'list', needsTarget:false, catalog:['all','local'] }] };
  const run = agents(ui.app, 'codex').catch(e => e);
  await ui.choose('Native plugins');
  await ui.choose('List');
  const dialog = ui.frames.find(frame => frame.menu?.pluginCatalog).menu;
  assert.equal(dialog.loading, true);
  return { ...ui, run, id: dialog.id };
}

test('slow plugin catalogs show local results, preserve the filter and refresh while inspecting details', async t => {
  const full = Promise.withResolvers();
  const requests = [];
  const plugin = { label:'Mail', value:'mail@work', status:'enabled', marketplace:'work', version:'1', source:'a-long-id' };
  const { app, frames, id, current, back, run } = await openCatalog(t, async req => {
    requests.push(req.catalog);
    return req.catalog === 'local' ? { rows:[plugin] } : full.promise;
  });
  assert.deepEqual(requests, ['all']);
  t.mock.timers.tick(2500);
  await tick();
  assert.deepEqual(requests, ['all','local']);
  assert.deepEqual(frames.at(-1).pluginCatalog, { scope:'local', installed:1, market:'work' });
  assert.equal(frames.at(-1).loading, true);
  await app.input({ id, plugin, filter:'mail' });
  await tick();
  assert.equal(current().title, 'Mail');
  assert.deepEqual(current().detailTable.at(-1), ['Source','a-long-id']);
  full.resolve({ rows:[{ ...plugin, source:'second', status:'available' }, plugin] });
  await tick();
  assert.equal(current().title, 'Mail');
  await back();
  assert.equal(current().selected, 1);
  assert.equal(current().value, 'mail');
  assert.equal(current().loading, false);
  assert.deepEqual(current().pluginCatalog, { scope:'all', installed:1, market:'work' });
  assert.deepEqual(current().rows.map(r => r.label), ['Mail · second', 'Mail · ong-id']);
  await back();
  await back();
  await back();
  assert.equal(await run, cancel);
});

test('full plugin results win over late local data and closed catalogs cannot update the next menu', async t => {
  const full = Promise.withResolvers();
  const local = Promise.withResolvers();
  const { app, frames, id, current, choose, back } = await openCatalog(t, req =>
    req.catalog === 'all' ? full.promise : local.promise);
  t.mock.timers.tick(2500);
  full.resolve({ rows:[], warning:'Partial results' });
  await tick();
  local.resolve({ rows:[{label:'late'}] });
  await tick();
  assert.equal(frames.at(-1).pluginCatalog.scope,'all');
  assert.equal(frames.at(-1).error,'Partial results');
  await app.input({ id, cancel:true });
  await tick();
  const next = Promise.withResolvers();
  app.link.call = () => next.promise;
  await choose('List');
  await back();
  next.resolve({ rows:[] });
  await tick();
  assert.equal(current().title, 'Codex · Native plugins');
});

test('plugin request failures keep local rows and surface the remote error', async t => {
  const { frames } = await openCatalog(t, async req => {
    if (req.catalog === 'all') throw Error('Remote failed');
    return { rows:[{label:'local',status:'disabled'}] };
  });
  const update = frames.at(-1);
  assert.equal(update.loading,false);
  assert.equal(update.error,'Remote failed');
  assert.equal(update.pluginCatalog.scope,'local');
  assert.equal(update.sessionRows[0].label,'local');
});

test('native plugin actions keep Host order and ids, and only submit confirmed targets', async () => {
  const calls = [];
  const { app, current, choose, answer, back } = fixture(async request => {
    calls.push(request);
    return { output: request.action === 'list' ? 'one\ntwo' : '' };
  });
  const backend = 'acp:sample';
  app.agents.push({ id: backend, label: 'Sample', installed: true, features: {
    nativePlugins: [{ id: 'marketplace-add', needsTarget: true }, { id: 'list', needsTarget: false }],
  } });
  const run = agents(app, backend);
  await choose('Native plugins');
  assert.equal(current().title, 'Sample · Native plugins');
  assert.deepEqual(current().rows.map(row => row.label), ['Marketplace add', 'List']);
  await choose('List');
  assert.deepEqual(calls, [{ op: 'backend-plugin', backend, action: 'list', target: undefined }]);
  assert.deepEqual(current().view, { kind: 'text', text: 'one\ntwo' });
  await back();
  assert.equal(current().selected, 1);
  await choose('Marketplace add');
  assert.equal(current().input, true);
  await answer({ text: '   ' });
  assert.equal(current().title, 'Sample · Native plugins');
  await choose('Marketplace add');
  await answer({ text: '  team plugins  ' });
  assert.match(current().title, /team plugins on lab/);
  await choose('Cancel');
  assert.equal(calls.length, 1);
  await choose('Marketplace add');
  await answer({ text: '  team plugins  ' });
  await choose('Confirm');
  assert.equal(calls.length, 2);
  assert.deepEqual(calls[1], { op: 'backend-plugin', backend, action: 'marketplace-add', target: 'team plugins' });
  assert.deepEqual(current().view, { kind: 'text', text: 'Done' });
  await answer({});
  await run;
});

test('agent management follows Host capabilities, separates accounts from keys and confirms the selected provider', async () => {
  const calls = [];
  const agent = { id:'other', label:'Other', installed:true, enabled:true, uninstallTarget:'managed',
    features:{logout:'provider', executableOverride:true, supportsApiKey:true, channelBinding:true} };
  const { app, current, choose } = fixture(async m => {
    if (m.op === 'list') return { backends:[agent] };
    if (m.action === 'status') return { providers: [
      {id:'key',via:'api_key',state:'ready'}, {id:'signed-out',state:'missing'},
      {id:'account',name:'Personal',via:'oauth',state:'ready'},
    ] };
    calls.push(m);
    return {};
  });
  app.agents = [agent];
  app.showRecent = () => {};
  app.refreshRecent = async () => {};
  const run = agents(app, agent.id).catch(e => e);
  const labels = () => current().rows.map(r => r.label);
  assert.deepEqual(labels(), ['Set as default', 'Logout', 'Channel binding', 'API keys', 'Launch arguments',
    'Check for updates', 'Reload runtime', 'Uninstall · managed', 'Disable in PUA', 'Set executable path']);
  await choose('Logout');
  assert.deepEqual(labels(), ['Personal']);
  await choose('Personal');
  assert.deepEqual(calls, []);
  await choose('Confirm');
  assert.deepEqual(calls, [{op:'auth',backend:'other',action:'logout',provider:'account'}]);
  await run;
});

test('MCP policy warns before Allow and confirms native reload with the target session instance', async () => {
  const requests = [];
  const { app, current, choose, back } = fixture(async request => {
    if (request.op === 'runtime') return {};
    if (request.op === 'mcp-access') return { servers: [], agentPolicy: 'ask',
      reloads: [{ key: 'codex/a', backendId: 'codex', title: 'A', instanceId: 'instance', idle: true }] };
    requests.push(request);
    return {};
  });
  const run = app.input({ text: '/pua:mcp', ticket: 1 });
  await tick();
  await choose('Servers and agent access');
  await choose('Agent grant policy');
  assert.ok(current().rows.some(r => r.label === '✓ Ask'));
  await choose('  Allow');
  await choose('Cancel');
  assert.deepEqual(requests, []);
  await choose('Agent grant policy');
  await choose('  Allow');
  await choose('Confirm');
  await choose('↻ Reload · A');
  await choose('Confirm');
  assert.deepEqual(requests, [
    { op: 'mcp-policy-set', mode: 'allow' },
    { op: 'mcp-reload', key: 'codex/a', instanceId: 'instance' },
  ]);
  await back();
  await back();
  await run;
});
