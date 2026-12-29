import test from 'node:test';
import assert from 'node:assert/strict';
import { pickSession } from '../agent-host/lib/tui/catalog.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';

test('open switch follows live replacements and catalog deletion without a stale captured row', async () => {
  const agents = [{ id: 'codex', label: 'Codex', installed: true, resumable: true }];
  const live = [{ backendId: 'codex', sessionId: 'a', key: 'codex/a', title: 'Old', status: 'running' }];
  let push, rows;
  const done = Promise.withResolvers();
  const link = { alias: 'test', async call({ op }, cb) {
    if (op === 'list') return { backends: agents, live };
    if (op === 'catalog-watch') push = cb;
  }};
  const app = { agent: 'codex', agents, live, link, links: new Map(), showRecent() {}, settings: {},
    ui: { active: { id: 1 }, ask: () => done.promise, send(e) { rows = e.sessionRows; } } };
  const view = pickSession(app, 'switch');
  await new Promise(r => setImmediate(r));
  push({ sessions: [{ id: 'a', title: 'Old', running: true }] });
  assert.equal(rows[0].status, 'running');
  app.live = link.live = [];
  push({ sessions: [{ id: 'a', title: 'New', running: false }] });
  assert.equal(rows[0].title, 'New');
  assert.equal(rows[0].status, 'idle');
  push({ sessions: [] });
  assert.deepEqual(rows, []);
  done.resolve();
  await view;
});

test('discard after turn end removes only the discarded draft from Sending', () => {
  const log = new Transcript();
  log.outbox.set('q', { text: 'queued' });
  log.apply({ events: [{ type: 'pending.changed', items: [{ id: 'q' }] }, { type: 'turn.end', time: 1000 }] });
  log.outbox.set('other', { text: 'new' });
  log.apply({ events: [{ type: 'pending.changed', items: [], discarded: ['q'] }] });
  assert.deepEqual([...log.outbox.keys()], ['other']);
});

import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { HostDirectory, sshAlias } from '../agent-host/lib/service/host-directory.js';
import { App } from '../agent-host/lib/tui/app.js';

async function workspace(t) {
  const root = await mkdtemp(join(tmpdir(), 'pua-sync-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  return root;
}

test('GUI and CLI share one durable host directory with no private fields', async t => {
  const root = await workspace(t);
  const directory = new HostDirectory(root), updates = [];
  const stop = directory.subscribe(list => updates.push(list.map(r => r.host)));
  await Promise.all([
    directory.change({action:'save', record:{...sshAlias('work'), id:'gui', password:'not-stored'}}),
    directory.change({action:'add', record:sshAlias('work')}),
    directory.change({action:'add', record:sshAlias('home')}),
  ]);
  assert.deepEqual(updates, [['work'], ['work','home']]);
  assert.equal('password' in (await directory.read())[0], false);
  await directory.change({action:'remove', alias:'work'});
  stop();
  assert.deepEqual(updates.at(-1), ['home']);
  assert.deepEqual(await new HostDirectory(root).read(), [sshAlias('home')]);
});

test('host identity persists across restarts and a fresh session uses the shared defaults', async t => {
  const root = await workspace(t);
  const first = new AgentHub({dataRoot: root});
  const {id,boot} = first.node;
  await first.state.preferences({backend:'codex', model:'m', effort:'high'});
  await first.dispose();
  const calls = [];
  const session = {
    ref:{backendId:'codex',sessionId:'test'}, cwd:'/tmp', status:'idle', subscribe:()=>()=>{}, history:async()=>[], dispose:async()=>{},
    capabilities:{
      models:{current:()=>({model:'other'}), list:async()=>[{id:'m'}], set:async v=>calls.push(v)},
      effort:{current:()=>null, levels:()=>[{id:'high'}], set:async v=>calls.push(v)},
    },
  };
  const hub = new AgentHub({dataRoot:root, load:async()=>({claudeBackend:{id:'claude'},codexBackend:{id:'codex',open:async()=>session},ACP_PRESETS:[]})});
  try {
    assert.equal(hub.node.id,id);
    assert.notEqual(hub.node.boot,boot);
    await hub.start({backendId:'codex',target:{kind:'create',cwd:'/tmp'}});
    assert.deepEqual(calls,[{model:'m'},'high']);
  } finally { await hub.dispose(); }
});

test('a lost acknowledgement is checked against the original id before another send', async () => {
  const app = new App(()=>{});
  app.agent = 'codex';
  app.agents = [{id:'codex',label:'Codex'}];
  app.key = 'codex/test';
  let id, calls = 0;
  app.link = {alias:'test', call:async m => {
    if (m.op === 'submit') {
      calls++;
      id = m.input.clientMessageId;
      app.link.closed = true;
      throw Error('lost connection');
    }
    assert.equal(m.op,'submission');
    assert.equal(m.clientMessageId,id);
    return {state:'accepted'};
  }};
  await assert.rejects(app.send('hello'), /lost connection/);
  app.link.closed = false;
  await app.send('hello');
  assert.equal(calls,1);
});

test('an older push cannot replace the fresh live session list when opening F2', async () => {
  const app = new App(() => {});
  const live = [{ key: 'codex/new', backendId: 'codex', sessionId: 'new' }];
  const link = { snapshot: { live: [] }, call: async () => ({ backends: [], live }) };
  assert.deepEqual((await app.snapshot(link)).live, live);
});

test('a fork has one public catalog ID before and after its first native submission', async t => {
  const root = await workspace(t);
  const session = {
    ref: { backendId: 'codex', sessionId: 'native' }, cwd: '/w', status: 'idle', capabilities: {fork:{fork:async anchor=>{assert.equal(anchor,'start-id');return {sessionId:'branch'};}}},
    subscribe: () => () => {}, history: async () => [], dispose: async () => {},
    submit: async () => ({ accepted: true }),
  };
  const codexBackend = {
    id: 'codex', open: async () => session,
    catalog: { list: async () => [{ id: 'native', title: { text: 'engine title' }, cwd: '/w' }] },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({
    codexBackend, claudeBackend: { id: 'claude' }, ACP_PRESETS: [],
  }) });
  try {
    session.history = async () => [{ type:'user.message', text:'start',anchor:'start-id' }, { type:'assistant.message', attemptId:'answer', text:'done' }];
    const parent = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
    const { id } = await hub.organize('codex', 'native', {
      action: 'fork', value: 'forked',
    });
    await hub.close(parent);
    session.ref.sessionId = id;
    codexBackend.catalog.list = async () => [{id, title:{text:'forked'}, cwd:'/w'}];
    session.history = async () => [];
    const key = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: id, cwd: '/w' } });
    const rows = async () => (await hub.sessions('codex')).map(row => [row.id, row.title, row.running]);
    assert.deepEqual(await rows(), [[id, 'forked', false]]);
    await hub.submit(key, { text: 'continue', clientMessageId: 'next' });
    session.status = 'running';
    assert.deepEqual(await rows(), [[id, 'forked', true]]);
  } finally { await hub.dispose(); }
});

test('open host directory refreshes paired devices and SSH hosts together', async () => {
  const { hosts } = await import('../agent-host/lib/tui/work.js');
  const done = Promise.withResolvers();
  const local = {
    alias: '', peer: 'old', names: [],
    async call({ op }) {
      if (op === 'hosts') return { hosts: this.names.map(alias => ({ alias })) };
      assert.equal(op, 'devices');
      return { devices: [{ id: this.peer, name: this.peer, dial: true }] };
    },
  };
  let rows;
  const ui = { active: { id: 1 }, ask(menu) { rows = menu.rows; return done.promise; },
    send(update) { rows = update.sessionRows; } };
  const view = hosts({ ui, connection: async () => local, link: local }, false);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(rows.map(row => row.value), ['', '@old']);
  local.peer = 'new';
  local.names = ['ssh'];
  await local.directoryChanged();
  assert.deepEqual(rows.map(row => row.value), ['', 'ssh', '@new']);
  const cancel = Error('cancel');
  done.reject(cancel);
  await assert.rejects(view, cancel);
  assert.equal(local.directoryChanged, undefined);
});

test('a directory update during the initial read cannot leave the switcher on the old revision', async () => {
  const { hosts } = await import('../agent-host/lib/tui/work.js');
  const local = {
    alias: '', snapshot: { directoryRevision: 1 },
    async call({ op }) {
      if (op === 'hosts') return { hosts: [] };
      const revision = this.snapshot.directoryRevision;
      this.snapshot = { directoryRevision: 2 };
      return { devices: [{ id: String(revision), name: 'paired', dial: true }] };
    },
  };
  let rows;
  const ui = { active: {}, ask(menu) { rows = menu.rows; return Promise.reject(Error('close')); } };
  await assert.rejects(hosts({ ui, connection: async () => local, link: local }, false), /close/);
  assert.deepEqual(rows.map(row => row.value), ['', '@2']);
});
