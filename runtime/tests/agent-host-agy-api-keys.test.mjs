import assert from 'node:assert/strict';
import { credentialScopeOf } from '../agent-host/lib/agents/api-keys.js';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands, runAgentCommand } from '../agent-host/lib/agents/commands.js';
import { AgentHub as BridgeAgentHub } from '../bridge/pua-bridge/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/pua-bridge/lib/agents/commands.js';

const KEY_A = 'dsh-test-gemini-key-aaaa';
const KEY_B = 'dsh-test-gemini-key-bbbb';
const PARENT_KEY = 'dsh-test-parent-key-pppp';
const implementations = [
  ['host', AgentHub, createAgentCommands, runAgentCommand, await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs')],
  ['bridge', BridgeAgentHub, bridgeCommands, bridgeRun, await import('../bridge/pua-bridge/lib/vendor/agent-backends/agent-backends.mjs')],
];

function fixture(t, implementation, { discardTokens = false } = {}) {
  const [, Hub, commandsOf, runCommand, vendor] = implementation;
  const root = mkdtempSync(join(tmpdir(), 'agy-api-keys-'));
  const saved = { DSH_HOME: process.env.DSH_HOME, GEMINI_API_KEY: process.env.GEMINI_API_KEY };
  process.env.DSH_HOME = join(root, 'dsh');
  process.env.GEMINI_API_KEY = PARENT_KEY;
  const dataRoot = join(root, 'agents');
  const dir = join(dataRoot, 'backends', 'acp-agy');
  const records = join(root, 'calls.jsonl');
  const script = join(root, 'agent.cjs');
  writeFileSync(script, [
    "const fs = require('node:fs');",
    "const record = method => fs.appendFileSync(process.argv[2], JSON.stringify({method, tag:process.argv[3], pid:process.pid, key:process.env.GEMINI_API_KEY ?? null, present:Object.hasOwn(process.env,'GEMINI_API_KEY')}) + '\\n');",
    "if (process.argv[3] === 'version') { record('version'); console.log('agy 0.1.0'); process.exit(0); }",
    "const rl = require('node:readline').createInterface({input:process.stdin});",
    "const send = (id,result) => process.stdout.write(JSON.stringify({jsonrpc:'2.0',id,result}) + '\\n');",
    "rl.on('line', line => {",
    "  const message = JSON.parse(line); record(message.method);",
    "  if (message.method === 'initialize') send(message.id,{protocolVersion:1,agentCapabilities:{sessionCapabilities:{list:{}}},authMethods:[{id:'gemini-api-key',name:'Gemini API key'}]});",
    "  if (message.method === 'authenticate') send(message.id,{});",
    "  if (message.method === 'session/list') send(message.id,{sessions:[{sessionId:'saved',cwd:process.cwd(),title:'Saved'}]});",
    "  if (message.method === 'session/new') send(message.id,{sessionId:'session-' + process.pid});",
    "  if (message.method === 'session/prompt') {",
    "    for (const [n,statuses] of [['in_progress','pending'],['done','in_progress'],['done','done']].entries()) {",
    "      const steps = statuses.map((status,i) => ({status,title:'Step '+i}));",
    "      const update = {sessionUpdate:'tool_call',toolCallId:'plan-'+n,name:'update_steps',title:'Update',status:'completed',rawInput:{steps}};",
    "      console.log(JSON.stringify({jsonrpc:'2.0',method:'session/update',params:{sessionId:message.params.sessionId,update}}));",
    "    }",
    "    send(message.id,{stopReason:'end_turn'});",
    "  }",
    "});",
  ].join('\n'));
  const backend = id => ({ id, descriptor: { label: id }, async detect() { return { installed: true }; } });
  const module = {
    ...vendor,
    claudeBackend: backend('claude'),
    codexBackend: backend('codex'),
    ACP_PRESETS: [{ ...vendor.ACP_PRESETS.find(spec => spec.key === 'agy'), command: process.execPath,
      args: [script, records, 'agy'], versionArgs: [script, records, 'version'] }],
    ...(discardTokens ? { fileChannelTokens: (...args) => ({ ...vendor.fileChannelTokens(...args), write() {} }) } : {}),
  };
  const hubs = [];
  const makeHub = () => {
    const hub = new Hub({ dataRoot, load: async () => module });
    hubs.push(hub);
    return hub;
  };
  const hub = makeHub();
  const run = (message, target = hub) => runCommand(commandsOf(target), { id: 1, backend: 'acp:agy', ...message });
  const calls = () => existsSync(records) ? readFileSync(records, 'utf8').trim().split('\n').map(line => JSON.parse(line)) : [];
  const last = method => calls().filter(call => call.method === method).at(-1);
  t.after(async () => {
    try { await Promise.all(hubs.map(item => item.dispose())); }
    finally {
      for (const [name, value] of Object.entries(saved)) {
        if (value === undefined) delete process.env[name];
        else process.env[name] = value;
      }
      rmSync(root, { recursive: true, force: true });
    }
  });
  return {
    root, dir, hub, vendor, run, calls, last, makeHub,
    save: (name, key, extra = {}) => run({ op: 'api-key-save', name, key, ...extra }),
    detect: () => hub.list({ cwd: root }),
    open: () => hub.start({ backendId: 'acp:agy', target: { kind: 'create', cwd: root } }),
    custom: () => hub.addCustomAgent({ label: 'Unmanaged', command: process.execPath, args: [script, records, 'custom'] }),
    tokenRef: id => vendor.channelTokenRef(`pua-${credentialScopeOf(dataRoot)}-acp-agy-${id}`),
  };
}

for (const implementation of implementations) {
  const [name] = implementation;
  test(name + ': Antigravity update_steps publishes partial and final completions to replay', { timeout: 15000 }, async t => {
    const f = fixture(t, implementation);
    const key = await f.open();
    const finished = Promise.withResolvers();
    const watch = f.hub.attach(key, frame => {
      if (frame.events?.some(e => e.type === 'turn.end')) finished.resolve();
    });
    const result = await f.hub.submit(key, { text: 'Plan', clientMessageId: 'plan' });
    assert.equal(result.accepted, true);
    await finished.promise;
    watch.detach();
    const snapshot = f.hub.attach(key, () => {});
    snapshot.detach();
    const plans = snapshot.events.filter(e => e.type === 'todo.write');
    const { callId } = snapshot.events.find(e => e.type === 'tool.call');
    const pair = f.hub.toolDetail(key, snapshot.instanceId, callId);
    assert.deepEqual(pair.events.map(e => e.type), ['tool.call', 'tool.result']);
    assert.throws(() => f.hub.toolDetail(key, 'stale', callId), { code: 'tool-detail-unavailable' });
    assert.deepEqual(plans.map(e => e.items.map(i => i.status)), [
      ['in_progress','pending'], ['completed','in_progress'], ['completed','completed'],
    ]);
  });

  test(name + ': the local ACP fixture lists and opens with only the inherited synthetic key', { timeout: 20_000 }, async t => {
    const f = fixture(t, implementation);
    assert.equal((await f.detect()).find(row => row.id === 'acp:agy').resumable, true);
    assert.equal(f.last('version').key, PARENT_KEY);
    assert.equal((await f.hub.sessions('acp:agy'))[0].id, 'saved');
    const key = await f.open();
    assert.equal(f.hub.attach(key, () => {}).key, key);
    assert.equal(f.last('session/new').key, PARENT_KEY);
  });

  test(name + ': agy key operations persist only metadata and owned credential refs', async t => {
    const f = fixture(t, implementation);
    assert.deepEqual((await f.run({ op: 'api-keys' })).result, { backend: 'acp:agy', active: null, keys: [] });
    const saved = await f.save('Gemini A', KEY_A, { baseUrl: '', model: '' });
    assert.equal(saved.ok, true);
    assert.deepEqual(saved.result, { backend: 'acp:agy', active: 'gemini-a',
      keys: [{ id: 'gemini-a', name: 'Gemini A', keyTail: 'aaaa' }] });
    assert.doesNotMatch(JSON.stringify(saved), /dsh-test|tokenRef|baseUrl|model/);
    const file = join(f.dir, 'api-keys.json');
    const metadata = readFileSync(file, 'utf8');
    assert.ok(metadata.includes(f.tokenRef('gemini-a')));
    assert.doesNotMatch(metadata, /dsh-test|baseUrl|model|wireApi/);
    assert.equal(existsSync(join(f.dir, 'channels.json')), false);
    assert.equal(existsSync(join(f.dir, 'prefs.json')), false);
    assert.equal(existsSync(join(f.dir, '..', 'acp:agy')), false);
    if (process.platform !== 'win32') assert.equal(statSync(file).mode & 0o777, 0o600);
    const tokens = f.vendor.fileChannelTokens(join(f.root, 'agents', 'credentials'));
    assert.equal(tokens.read(f.tokenRef('gemini-a')), KEY_A);
    assert.deepEqual((await f.run({ op: 'api-keys' }, f.makeHub())).result, saved.result);
    assert.equal((await f.save('Gemini B', KEY_B)).result.active, 'gemini-b');
    assert.equal((await f.run({ op: 'api-key-use', keyId: 'gemini-a' })).result.active, 'gemini-a');
    tokens.write('CHANNEL_OTHER_TOKEN', 'synthetic-unrelated');
    const removed = await f.run({ op: 'api-key-remove', keyId: 'gemini-a' });
    assert.equal(removed.result.active, null);
    assert.deepEqual(removed.result.keys.map(row => row.id), ['gemini-b']);
    assert.equal(tokens.read(f.tokenRef('gemini-a')), undefined);
    assert.equal(tokens.read('CHANNEL_OTHER_TOKEN'), 'synthetic-unrelated');
  });

  test(name + ': agy rejects bad keys and failed key writes', async t => {
    const f = fixture(t, implementation, { discardTokens: true });
    assert.equal((await f.save('Gemini', 'two words')).error.code, 'api-key-invalid');
    assert.equal((await f.save('Gemini', '')).error.code, 'bad-request');
    assert.equal((await f.save('Gemini', KEY_A)).error.code, 'api-key-store-failed');
    assert.equal((await f.run({ op: 'api-key-use', keyId: 'missing' })).error.code, 'unknown-api-key');
    assert.equal((await f.run({ op: 'api-key-remove', keyId: 'missing' })).error.code, 'unknown-api-key');
  });

  test(name + ': saved agy keys reach new catalog/open children while an existing session keeps its environment', { timeout: 20_000 }, async t => {
    const f = fixture(t, implementation);
    assert.equal((await f.save('Gemini A', KEY_A)).ok, true);
    assert.deepEqual((await f.detect()).find(row => row.id === 'acp:agy').apiKey, { id: 'gemini-a', name: 'Gemini A' });
    assert.equal(f.last('version').key, KEY_A);
    const first = await f.open();
    assert.equal(f.last('session/new').key, KEY_A);
    const versionCount = f.calls().filter(call => call.method === 'version').length;
    assert.equal((await f.save('Gemini B', KEY_B)).ok, true);
    assert.equal((await f.hub.sessions('acp:agy'))[0].id, 'saved');
    assert.equal(f.last('session/list').key, KEY_B);
    assert.equal(f.calls().filter(call => call.method === 'version').length, versionCount);
    await f.open();
    assert.equal(f.last('session/new').key, KEY_B);
    let finished;
    const ended = new Promise(resolve => { finished = resolve; });
    const listener = message => { if (message.events?.some(event => event.type === 'turn.end')) finished(); };
    const attachment = f.hub.attach(first, listener);
    try {
      assert.equal((await f.hub.submit(first, { text: 'observe synthetic environment', clientMessageId: 'first' })).accepted, true);
      await ended;
      assert.equal(f.last('session/prompt').key, KEY_A);
    } finally { attachment.detach(); }
    const custom = await f.custom();
    await f.hub.start({ backendId: custom.id, target: { kind: 'create', cwd: f.root } });
    assert.equal(f.last('session/new').tag, 'custom');
    assert.equal(f.last('session/new').key, PARENT_KEY);
    assert.equal(process.env.GEMINI_API_KEY, PARENT_KEY);
  });

  test(name + ': inactive agy keys inherit the parent, but a missing selected token cannot start a child', { timeout: 20_000 }, async t => {
    const f = fixture(t, implementation);
    assert.equal((await f.save('Gemini A', KEY_A)).ok, true);
    await f.detect();
    const unused = await f.run({ op: 'api-key-use', keyId: null });
    assert.equal(unused.result.active, null);
    assert.equal(unused.result.keys[0].keyTail, 'aaaa');
    await f.hub.sessions('acp:agy');
    assert.equal(f.last('session/list').key, PARENT_KEY);
    delete process.env.GEMINI_API_KEY;
    await f.hub.sessions('acp:agy');
    assert.equal(f.last('session/list').present, false);
    assert.equal(f.last('session/list').key, null);
    assert.equal((await f.run({ op: 'api-key-use', keyId: 'gemini-a' })).ok, true);
    f.vendor.fileChannelTokens(join(f.root, 'agents', 'credentials')).erase(f.tokenRef('gemini-a'));
    process.env.GEMINI_API_KEY = PARENT_KEY;
    const count = f.calls().length;
    await assert.rejects(f.hub.sessions('acp:agy'));
    await assert.rejects(f.open());
    assert.equal(f.calls().length, count, 'neither a catalog nor a session may fall back to the parent credential');
    assert.equal(process.env.GEMINI_API_KEY, PARENT_KEY);
  });
}
