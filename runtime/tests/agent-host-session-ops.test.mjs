import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands as hostCommands, runAgentCommand as hostRun } from '../agent-host/lib/agents/commands.js';
import { AgentHub as BridgeHub } from '../bridge/pua-bridge/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/pua-bridge/lib/agents/commands.js';

const ok = reply => { assert.equal(reply.ok, true, JSON.stringify(reply.error)); return reply.result; };
const failed = (reply, code) => { assert.equal(reply.ok, false); assert.equal(reply.error.code, code, reply.error.message); };

const image = { id: 'img1', width: 2, height: 3, mediaType: 'image/png', read: async () => new Uint8Array([1]) };

function fullCapabilities(calls) {
  let older = 2;
  const record = name => async (...args) => { calls.push([name, ...args]); };
  return {
    transcript: {
      hasOlder: () => older > 0,
      older: () => { calls.push(['older']); return [{type:'user.message',text:'page ' + older--}]; },
    },
    goals: { tokenBudget: true, set: record('goal.set'), pause: record('goal.pause'), resume: record('goal.resume'), clear: record('goal.clear') },
    subagents: {
      async interrupt(agentId) { calls.push(['subagent.interrupt', agentId]); return agentId === 'known'; },
      async history(agentId, window) {
        calls.push(['subagent.history', agentId, window]);
        return {
          events: [
            { type: 'assistant.message', id: 'm1', parentCallId: 'task1', text: 'looked', images: [image] },
            { type: 'tool.call', callId: 'c1', parentCallId: 'task1', name: 'Read' },
          ],
          parentAgentId: null, uuids: ['u1', 'u2'], hasOlder: true, skippedFromStart: 40, sourceCursor: 'next',
        };
      },
    },
    context: { async usage(detail) {
      calls.push(['context', detail]);
      return { used: 10, max: 100, categories: [], ...(detail === 'full' ? { files: [{ path: '/work/CLAUDE.md', tokens: 4 }] } : {}) };
    } },
    mcp: { status: async () => [], reconnect: record('mcp.reconnect'), toggle: record('mcp.toggle') },
    rename: { rename: record('rename') },
    fork: { fork: async () => ({ backendId: 'claude', sessionId: 'copy' }) },
    rewind: { rewind: async () => ({ kind: 'refused', reason: 'no' }) },
  };
}

function fixture(t, Hub, commands, run) {
  const root = mkdtempSync(join(tmpdir(), 'agent-session-ops-'));
  const calls = [];
  const backend = (id, capabilities) => ({ id, descriptor: { label: id }, detect: async () => ({ installed: true }), async open(target) {
    return {
      ref: { backendId: id, sessionId: target.sessionId }, cwd: root, status: 'idle', capabilities,
      history: async () => [], subscribe: () => () => {}, dispose: async () => {},
    };
  } });
  const hub = new Hub({ dataRoot: root, maxLive: 8, load: async () => ({
    claudeBackend: backend('claude', fullCapabilities(calls)),
    codexBackend: backend('codex', { mcp: { status: async () => [], reconnect: async () => {} } }),
    ACP_PRESETS: [],
  }) });
  const ops = commands(hub);
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { hub, calls, call: message => run(ops, message),
    async open(backendId) {
      const key = await hub.start({ backendId, target: { kind: 'resume', sessionId: 's1', cwd: root } });
      calls.length = 0;
      return key;
    } };
}

for (const [name, Hub, commands, run] of [['host', HostHub, hostCommands, hostRun], ['bridge', BridgeHub, bridgeCommands, bridgeRun]]) {
  test(`${name}: older pages are per session, repeatable across readers and separate from the live feed`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('claude');
    const view = ok(await f.call({ op:'attach', key }));
    assert.equal(view.capabilities.olderHistory, true);
    const read = (cursor, instanceId = view.instanceId) => f.call({op:'history-older',key,instanceId,cursor});
    failed(await read(-1), 'bad-request');
    failed(await read(0, 'other'), 'not-live');
    failed(await read(9), 'bad-request');
    const [one, two] = (await Promise.all([read(0),read(0)])).map(ok);
    assert.deepEqual(one, two);
    assert.equal(one.next,1);
    assert.equal(one.events[0].text,'page 2');
    const end = ok(await read(1));
    assert.equal(end.next,undefined);
    assert.equal(end.events[0].text,'page 1');
    assert.deepEqual(ok(await read(0)), one);
    assert.deepEqual(f.calls, [['older'],['older']]);
    assert.deepEqual(ok(await f.call({op:'attach',key})).events,view.events);
  });

  test(`${name}: capabilities flag each op where it works and only there`, async t => {
    const f = fixture(t, Hub, commands, run);
    const flags = ['goals', 'subagents', 'subagentHistory', 'mcpReconnect', 'mcpToggle', 'rename', 'fork', 'rewind'];
    const pick = caps => Object.fromEntries(flags.map(flag => [flag, caps[flag]]));
    assert.deepEqual(pick(ok(await f.call({ op: 'capabilities', key: await f.open('claude') }))), Object.fromEntries(flags.map(flag => [flag, true])));
    assert.deepEqual(pick(ok(await f.call({ op: 'capabilities', key: await f.open('codex') }))), {
      goals: false, subagents: false, subagentHistory: false, mcpReconnect: true, mcpToggle: false, rename: false, fork: false, rewind: false,
    });
  });

  test(`${name}: goals are set with an objective and budget, paused, resumed and cleared`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('claude');
    assert.deepEqual(ok(await f.call({ op: 'goal', key, action: 'set', objective: 'ship it', tokenBudget: 50000 })), {});
    ok(await f.call({ op: 'goal', key, action: 'set', objective: 'ship it' }));
    for (const action of ['pause', 'resume', 'clear']) ok(await f.call({ op: 'goal', key, action }));
    assert.deepEqual(f.calls, [
      ['goal.set', 'ship it', { tokenBudget: 50000 }], ['goal.set', 'ship it', undefined],
      ['goal.pause'], ['goal.resume'], ['goal.clear'],
    ]);
    failed(await f.call({ op: 'goal', key, action: 'set', objective: '  ' }), 'bad-request');
    failed(await f.call({ op: 'goal', key, action: 'set', objective: 'x', tokenBudget: 0 }), 'bad-request');
    failed(await f.call({ op: 'goal', key, action: 'finish' }), 'bad-request');
    assert.equal(f.calls.length, 5);
    failed(await f.call({ op: 'goal', key: await f.open('codex'), action: 'pause' }), 'unsupported');
  });

  test(`${name}: a subagent is stopped by its id, and its older transcript comes in pages`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('claude');
    assert.deepEqual(ok(await f.call({ op: 'subagent-stop', key, agentId: 'known' })), { stopped: true });
    assert.deepEqual(ok(await f.call({ op: 'subagent-stop', key, agentId: 'gone' })), { stopped: false });
    const { events, ...paging } = ok(await f.call({ op: 'subagent-history', key, agentId: 'task1' }));
    assert.deepEqual(events[0].images, [{ id: 'img1', width: 2, height: 3, mediaType: 'image/png' }]);
    assert.equal(await f.hub.image(key, 'img1'), image);
    assert.deepEqual(paging, { parentAgentId: null, uuids: ['u1', 'u2'], hasOlder: true, skippedFromStart: 40, sourceCursor: 'next' });
    ok(await f.call({ op: 'subagent-history', key, agentId: 'task1', window: { count: 20, skipFromStart: 40, sourceCursor: 'next' } }));
    assert.deepEqual(f.calls.slice(2).map(call => call[2]), [undefined, { count: 20, skipFromStart: 40, sourceCursor: 'next' }]);
    for (const window of [null, { count: 0, skipFromStart: 1 }, { count: 1, skipFromStart: -1 }, { count: 1, skipFromStart: 0, sourceCursor: 3 }]) {
      failed(await f.call({ op: 'subagent-history', key, agentId: 'task1', window }), 'bad-request');
    }
    failed(await f.call({ op: 'subagent-stop', key }), 'bad-request');
    const codex = await f.open('codex');
    failed(await f.call({ op: 'subagent-stop', key: codex, agentId: 'a' }), 'unsupported');
    failed(await f.call({ op: 'subagent-history', key: codex, agentId: 'a' }), 'unsupported');
  });

  test(`${name}: context usage is the summary unless the full detail is asked for`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('claude');
    assert.deepEqual(ok(await f.call({ op: 'context', key })), { used: 10, max: 100, categories: [] });
    assert.deepEqual(ok(await f.call({ op: 'context', key, detail: 'full' })).files, [{ path: '/work/CLAUDE.md', tokens: 4 }]);
    failed(await f.call({ op: 'context', key, detail: 'everything' }), 'bad-request');
    assert.deepEqual(f.calls, [['context', 'summary'], ['context', 'full']]);
  });

  test(`${name}: MCP servers reconnect and turn on or off by name where the session can`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('claude');
    ok(await f.call({ op: 'mcp-reconnect', key, server: 'github' }));
    ok(await f.call({ op: 'mcp-toggle', key, server: 'github', enabled: false }));
    assert.deepEqual(f.calls, [['mcp.reconnect', 'github'], ['mcp.toggle', 'github', false]]);
    failed(await f.call({ op: 'mcp-toggle', key, server: 'github', enabled: 'no' }), 'bad-request');
    failed(await f.call({ op: 'mcp-reconnect', key }), 'bad-request');
    const codex = await f.open('codex');
    ok(await f.call({ op: 'mcp-reconnect', key: codex, server: 'github' }));
    failed(await f.call({ op: 'mcp-toggle', key: codex, server: 'github', enabled: true }), 'unsupported');
  });

  test(`${name}: a session is renamed where its backend keeps titles`, async t => {
    const f = fixture(t, Hub, commands, run);
    const key = await f.open('claude');
    assert.deepEqual(ok(await f.call({ op: 'rename', key, title: 'Release prep' })), {});
    assert.deepEqual(f.calls, [['rename', 'Release prep']]);
    failed(await f.call({ op: 'rename', key, title: ' ' }), 'bad-request');
    failed(await f.call({ op: 'rename', key: await f.open('codex'), title: 'x' }), 'unsupported');
  });
}

test('older history keeps whole turns, compacts tools and returns their full detail on demand', async () => {
  const { HistoryPages } = await import('../agent-host/lib/agents/history-pages.js');
  let attempts = 0;
  const long = 'x'.repeat(1700 * 1024);
  const call = {type:'tool.call',callId:'read',name:'read',presentation:{card:'read'}};
  const result = {type:'tool.result',callId:'read',text:'body'.repeat(4096),presentation:{card:'read'}};
  const events = [
    {type:'turn.start'}, {type:'user.message',text:long}, call, result, {type:'turn.end'},
    {type:'goal.message',goal:{id:'g',objective:'new'}}, {type:'turn.start'}, {type:'assistant.message',text:long}, {type:'turn.end'},
  ];
  const pages = new HistoryPages({
    hasOlder: () => attempts < 2,
    older: () => ++attempts === 1 ? [] : events,
  }, batch => batch, 'instance');
  const latest = await pages.read(0);
  assert.deepEqual(latest.events.map(e => e.seq),[-4,-3,-2,-1]);
  assert.deepEqual(latest.events.map(({seq,...e})=>e), events.slice(5));
  const earlier = await pages.read(latest.next);
  assert.equal(earlier.next,undefined);
  assert.equal(earlier.events[2].detailRef,'instance');
  assert.equal(earlier.events[3].text,undefined);
  assert.deepEqual((await pages.detail('read')).events,[{...call,seq:-7},{...result,seq:-6}]);
  assert.equal(attempts,2);
});

test('the current goal survives feed eviction and resets without borrowing a subagent goal', async () => {
  const { retain, recovery } = await import('../agent-host/lib/agents/session-history.js');
  const live = { retained: new Map(), feed: { floor: 0 } };
  const goal = { type: 'goal.change', operation: 'set', goal: { id: 'g', objective: 'Read', phase: 'active' } };
  retain(live, 1, goal);
  assert.deepEqual(recovery(live), []);
  live.feed.floor = 3;
  retain(live, 2, { ...goal, parentCallId: 'side', goal: { id: 'child' } });
  assert.deepEqual(recovery(live), [goal]);
  const clear = { type: 'goal.change', operation: 'clear' };
  retain(live, 3, clear);
  assert.deepEqual(recovery(live), [clear]);
  retain(live, 4, { type: 'session.reset' });
  assert.deepEqual(recovery(live), []);
});
