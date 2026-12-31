import assert from 'node:assert/strict';
import test from 'node:test';
import { InteractionPanels } from '../agent-host/lib/agents/interaction-panels.js';
import { sessionPanels } from '../agent-host/lib/agents/session-panels.js';
import { policy as codex } from '../agent-host/lib/agents/harnesses/codex/adapter.js';
import { policy as claude } from '../agent-host/lib/agents/harnesses/claude/adapter.js';

function fixture(methods, policy = codex) {
  const calls = [];
  const native = policy === codex ? { version: '0.180.0', threadId: 'T', call(method, params) {
    calls.push([method, params]);
    assert.ok(method in methods, method);
    return typeof methods[method] === 'function' ? methods[method](params) : methods[method];
  } } : { query: () => methods };
  const live = { instanceId: 'test', activity: {}, queue: [], session: {
    ref: { sessionId:'s' }, status: 'idle', capabilities: { native },
  } };
  const panels = new InteractionPanels(live);
  const available = sessionPanels(live, policy, () => {});
  const names = available.map(x => x.name);
  async function open(name) {
    const plugin = available.find(x => x.name === 'pua/' + name)?.panel;
    assert.ok(plugin, name);
    const command = panels.open(name, plugin, '');
    const page = { async step(action, changes = {}) {
      const fields = page.schema?.components.filter(x => x.id).map(x => [x.id, x.value]) ?? [];
      const result = await panels.request({ ...command, action, values: { ...Object.fromEntries(fields), ...changes } }, plugin);
      command.ticket = result.ticket;
      page.schema = result.schema;
      return result.schema ?? result;
    } };
    page.first = await page.step();
    return page;
  }
  return { calls, open, names };
}

test('Codex scopes login and workspace requests to advertised actions, leaving secrets and opaque IDs off the form', async () => {
  const accounts = { sessions: [{ sessionId: 'private-login-id', isActive: true, email:'a@example.com',
    workspaces: [{ accountId:'w1', name:'Active' },{ accountId:'w2', name:'Deactivated', isDeactivated:true }] }] };
  const f = fixture({ 'accountSession/list':accounts, 'accountSession/switch':{ auth_url:'https://test.invalid/sso', login_id:'private' },
    'accountSession/add':{ authUrl:'https://test.invalid', loginId:'login' }, 'account/login/cancel':{ status:'canceled' } });
  const page = await f.open('accounts');
  assert.doesNotMatch(JSON.stringify(page.schema), /private-login-id|Deactivated/);
  assert.ok(!page.schema.actions.some(a => a.id === 'add'));
  const login = await page.step('switch');
  assert.equal(login.components[0].text, 'https://test.invalid/sso');
  assert.deepEqual(f.calls.at(-1)[1], { accountId:'w1', sessionId:'private-login-id', allowBrowserLogin:true });
  await page.step('cancel');
  assert.equal(f.calls.at(-1)[1].loginId, 'private');
  accounts.supportsChatgptAccountSwitching = true;
  const add = await f.open('accounts');
  await add.step('add');
  assert.equal(f.calls.at(-1)[1].switchToAddedAccount, false);
  await add.step('cancel');
  assert.equal(f.calls.at(-1)[1].loginId, 'login');
});

test('Codex features, hooks, apps and destructive memory reset honour distinct scopes and confirmations', async () => {
  const hook = { key:'a.b', eventName:'Start', handlerType:'command', command:'true', enabled:true, sourcePath:'hooks.json',
    currentHash:'hash', trustStatus:'untrusted' };
  const f = fixture({
    'experimentalFeature/list':{ data:[{ name:'native', stage:'beta', enabled:false }] },
    'experimentalFeature/enablement/set':params => params,
    'hooks/list':() => ({ data:[{ hooks:[{...hook}], errors:[], warnings:[] }] }),
    'app/list':{ data:[{ id:'some.app', name:'app', isEnabled:true }] },
    'app/read':{ apps:[{ id:'some.app', toolSummaries:[{ name:'get', description:'Tool' }] }] },
    'config/value/write':{ status:'okOverridden' }, 'memory/status':{}, 'thread/memory/read':{}, 'memory/reset':{},
  });
  const features = await f.open('features');
  await features.step('view');
  await features.step('toggle');
  assert.deepEqual(f.calls.at(-1)[1].enablement, { native:true });
  const hooks = await f.open('hooks');
  await hooks.step('inspect');
  hook.currentHash = 'changed';
  assert.match((await hooks.step('trust')).notice, /changed/);
  assert.ok(!f.calls.some(([k]) => k === 'config/value/write'));
  const apps = await f.open('apps');
  assert.equal((await apps.step('view')).components.at(-1).text,'Tool');
  assert.match((await apps.step('toggle')).notice, /overrides/);
  assert.equal(f.calls.at(-1)[1].keyPath, 'apps."some.app".enabled');
  const memory = await f.open('memory');
  assert.match(memory.schema.actions.find(a => a.id === 'reset').confirm,/ALL/);
  await memory.step('reset');
  assert.deepEqual(f.calls.at(-1),['memory/reset',{}]);
});

test('Codex sharing preserves non-owner grants, requires explicit upload and validates targets', async () => {
  const f = fixture({
    'plugin/share/list':{ data:[{ plugin:{ name:'Demo', shareContext:{ remotePluginId:'p', discoverability:'PRIVATE',
      sharePrincipals:[{name:'Owner',role:'owner',principalType:'user',principalId:'o'},
        {name:'Team',role:'editor',principalType:'group',principalId:'g'}] } } }] },
    'plugin/share/save':{ shareUrl:'https://test.invalid/demo' },
    'plugin/share/updateTargets':{ discoverability:'PRIVATE', principals:[] },
    'plugin/share/checkout':{ pluginPath:'/tmp/demo',pluginName:'demo' }, 'plugin/share/delete':{},
  });
  const p = await f.open('plugin-share');
  await p.step('inspect');
  assert.equal((await p.step('edit')).components.at(-1).value, 'group g editor');
  await p.step('publish');
  assert.deepEqual(f.calls.at(-1)[1].shareTargets,[{ principalId:'g', principalType:'group', role:'editor' }]);
  const upload = await f.open('plugin-share');
  await upload.step('new');
  assert.match((await upload.step('publish',{ path:'/demo', targets:'user o owner' })).components[0].text, /Expected/);
  assert.equal((await upload.step('publish',{ targets:'' })).components[0].text,'https://test.invalid/demo');
  for (const id of ['checkout','delete']) {
    const item = await f.open('plugin-share');
    await item.step('inspect');
    await item.step(id);
    assert.deepEqual(f.calls.at(-1),['plugin/share/'+id, { remotePluginId:'p' }]);
  }
});

test('server queue reorders by stable ID and edits UTF-8 text without losing attachment or placeholder offsets', async () => {
  const rows = ['a','b','c'].map(id => ({ id, input:[{type:'text', text:id}] }));
  rows[0] = { id:'a', responsesapiClientMetadata:{test:'yes'}, input:[
    { type:'text', text:'你@x后', text_elements:[{byteRange:{start:3,end:5}}] },
    { type:'image',fileId:'abc' },{type:'mention',name:'m',path:'/m'}] };
  const f = fixture({ 'thread/queue/list':() => ({ data:structuredClone(rows) }),
    'thread/queue/reorder':{},'thread/queue/update':{} });
  const page = await f.open('server-queue');
  await page.step('move');
  await page.step('reorder',{position:'2'});
  assert.deepEqual(f.calls.at(-2)[1].queuedSubmissionIds,['b','a','c']);
  await page.step('edit');
  await page.step('save',{part0_0:'你好',part2path:'/v'});
  const update = f.calls.at(-2)[1];
  assert.deepEqual(update.input,[{type:'text',text:'你好@x后',text_elements:[{byteRange:{start:6,end:8}}]},
    rows[0].input[1],{type:'mention',name:'m',path:'/v'}]);
  assert.deepEqual(update.responsesapiClientMetadata,{test:'yes'});
  await page.step('edit');
  rows[0].input[0].text = 'external change';
  assert.equal((await page.step('save')).components[0].label,'Conflict');
  assert.equal(f.calls.filter(([k]) => k === 'thread/queue/update').length,1);
});

test('Claude controls call only published SDK methods and keep server config out of panel projections', async () => {
  const calls = [];
  const result = { name:'tool', status:'connected', config:{env:{DO_NOT_DISPLAY:'private'}},
    tools:[{ _meta:{ui:{resourceUri:'ui://view'}} }] };
  const f = fixture({ mcpServerStatus:() => [result], readMcpResource:(server,uri) => ({contents:[{uri,text:server}]}),
    setMcpPermissionModeOverride:(...args) => {calls.push(args);return {};},
    setMcpServers:servers => {calls.push(servers);return {added:Object.keys(servers),removed:[],errors:{}};},
    updateSettings:(...args) => calls.push(args), setMaxThinkingTokens:(...args) => calls.push(args),
  },claude);
  const read = await f.open('resources');
  assert.doesNotMatch(JSON.stringify(read.schema), /private/);
  assert.equal((await read.step('read')).components[0].text,'tool');
  const perms = await f.open('session-mcp');
  await perms.step('permissions');
  await perms.step('apply',{ mode:'inherit' });
  assert.deepEqual(calls.pop(),['tool', null]);
  const servers = await f.open('session-mcp');
  await servers.step('edit');
  assert.match((await servers.step('replace',{servers:'{"pua_mcp":{"command":"example"}}'})).notice, /reserved/);
  const add = await f.open('session-mcp');
  await add.step('edit');
  await add.step('replace',{servers:'{"custom":{"command":"example"}}'});
  assert.deepEqual(calls.pop(), {custom:{command:'example'}});
  await (await f.open('thinking-budget')).step('apply',{ tokens:'0' });
  assert.deepEqual(calls.pop(), [0]);
  await (await f.open('settings')).step('style',{value:'custom'});
  assert.deepEqual(calls.pop(), ['localSettings',{outputStyle:'custom'}]);
  assert.equal(fixture({},claude).names.length,0);
});

test('Two clients may keep the same command open. Conflicting saves preserve the first edit', async () => {
  let data = [{id: 'm', input: [{type:'text', text:'original'}]}];
  const f = fixture({
    'thread/queue/list': () => ({data}),
    'thread/queue/update': ({input}) => { data = [{...data[0],input}]; return {queuedSubmission:data[0]}; },
  });
  const clients = await Promise.all([f.open('server-queue'), f.open('server-queue')]);
  await Promise.all(clients.map(p => p.step('edit')));
  const [, stale] = await Promise.all(clients.map((p,i) => p.step('save',{body:'client '+i})));
  assert.equal(data[0].input[0].text,'client 0');
  assert.equal(stale.components[0].label,'Conflict');
  assert.equal(f.calls.filter(([method]) => method === 'thread/queue/update').length,1);
});

test('Search opens an unloaded turn at its native inclusive cursor without resuming the session', async () => {
  const f = fixture({
    'thread/search':{data:[{thread:{id:'other'},snippet:'fragment'}]},
    'thread/searchOccurrences':{data:[{turnId:'old',itemId:'a',snippet:'fragment',turnCursor:'cursor'}]},
    'thread/turns/list':{data:[{id:'old',items:[{type:'userMessage',id:'u',content:[{type:'text',text:'request'}]},
      {type:'agentMessage',id:'a',text:'full fragment in context'}]}]},
  });
  const page = await f.open('search');
  await page.step('all',{query:'fragment'});
  await page.step('view');
  const result = await page.step('view');
  assert.deepEqual(result.components.map(c => c.text),['full fragment in context','request']);
  assert.deepEqual(f.calls.at(-1),['thread/turns/list',{threadId:'other',cursor:'cursor',limit:1,itemsView:'full',sortDirection:'desc'}]);
});

test('Host rewind and in-place truncation can select older anchors without accepting child prompts', async () => {
  const used = [];
  const live = { activity:{}, queue:[], feed:{entries:new Map()}, retained:new Map(),
    older:{async read(index) {
      assert.equal(index,0);
      return {events:[{type:'user.message',text:'old',anchor:'a'}, {type:'user.message',text:'child',parentCallId:'c',anchor:'bad'}]};
    }},
    session:{status:'idle',capabilities:{native:{version:'0.180.0',call(){},revert:a=>used.push(a)},
      rewind:{rewind(a){ used.push(a); return {session:{sessionId:'new'}}; }}}}};
  const rows = sessionPanels(live,codex);
  for (const name of ['rewind','revert']) {
    const {panel:p} = rows.find(r => r.name === 'pua/' + name);
    const initial = await p.open();
    const more = await p.action({action:'older', state:initial.state});
    assert.deepEqual([...more.state.anchors.values()],['a']);
    if (name === 'revert') await p.action({action:'remove',state:more.state,values:{item:'1 · old'}});
    else {
      const confirm = await p.action({action:'preview',state:more.state,values:{prompt:'1 · old'}});
      await p.action({action:'apply',state:confirm.state});
    }
  }
  assert.deepEqual(used,['a','a']);
});

test('Codex plugin sharing without ChatGPT access explains the native login requirement', async () => {
  const f = fixture({ 'plugin/share/list': async () => { throw new Error('list remote plugin shares: ChatGPT authentication required'); } });
  const page = await f.open('plugin-share');
  assert.equal(page.first.closed,true);
  assert.match(page.first.notice,/Sign in with ChatGPT/);
});

test('server queue surfaces an external change between update and readback without retrying the write', async () => {
  const row = { id:'m', input:[{type:'text',text:'original'}] };
  let latest = row;
  const f = fixture({
    'thread/queue/list': () => ({data:[latest]}),
    'thread/queue/update': ({input}) => {
      latest = { ...row, input:[{type:'text',text:'another writer'}] };
      return {queuedSubmission:{...row,input}};
    },
  });
  const page = await f.open('server-queue');
  await page.step('edit');
  const result = await page.step('save',{body:'my edit'});
  assert.equal(result.components[0].label,'Queue changed');
  assert.match(result.components.at(-1).value,/another writer/);
  assert.equal(f.calls.filter(([name])=>name==='thread/queue/update').length,1);
});

test('Claude updating managed tools preserves manual entries and never replaces SDK or startup entries', async () => {
  const active = [], calls = [];
  const api = { mcpServerStatus: () => active, setMcpServers(data) {
    calls.push(data);
    return { added: Object.keys(data), removed: [], errors: {} };
  } };
  const f = fixture(api, claude);
  const edit = async servers => {
    const panel = await f.open('session-mcp');
    await panel.step('edit');
    return panel.step('replace', { servers: JSON.stringify(servers) });
  };
  const manual = { local: { command: 'example' } };
  const notes = { name: 'notes', command: 'relay', args: ['notes'] };
  const refresh = (before = new Map(), rows = [notes]) => claude.refreshMcp({ query: () => api }, rows, before, rows);
  await edit(manual);
  calls.length = 0;
  active.push({ name: 'sdk', config: { type: 'sdk' } });
  assert.equal(await refresh(), false);
  active.pop();
  assert.equal(await refresh(new Map([['startup', 'v1']])), false);
  assert.deepEqual(calls, []);
  assert.equal(await refresh(), true);
  const relay = { type: 'stdio', command: 'relay', args: ['notes'] };
  assert.deepEqual(calls.pop(), { ...manual, notes: relay });
  assert.match((await edit({ notes: { command: 'other' } })).notice, /reserved/);
  await edit({});
  assert.deepEqual(calls.pop(), { notes: relay });
  assert.equal(await refresh(new Map([['notes','v1']]), []), true);
  assert.deepEqual(calls.pop(), {});
});
