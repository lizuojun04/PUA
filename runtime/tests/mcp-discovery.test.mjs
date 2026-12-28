import { directorySources } from '../agent-host/lib/agents/directory-plugins.js';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, readdir, rm, stat, symlink, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { tmpdir } from 'node:os';
import test from 'node:test';
import { mobileCatalog } from '../agent-host/lib/managed/catalog.js';
import { importServers, parseMcpJson } from '../agent-host/lib/managed/import-servers.js';
import { directoryPage, directoryVariant, npmCompatible, npmSupport } from '../agent-host/lib/managed/mcp-directory.js';
import { mcpServers, addMcp } from '../agent-host/lib/tui/mcp.js';
import { mcp } from '../agent-host/lib/tui/manage.js';
import { App } from '../agent-host/lib/tui/app.js';
import { UI, cancel } from '../agent-host/lib/tui/ui.js';

const anchor = process.env.DSH_PREFIX && join(process.env.DSH_PREFIX, 'package.json');
async function fixture(t) {
  const home = await mkdtemp(join(tmpdir(),'pua-cli-scan-'));
  const original = {...process.env};
  for (const key of ['CODEX_HOME','CLAUDE_CONFIG_DIR','KIMI_SHARE_DIR','PI_CODING_AGENT_DIR',
    'XDG_CONFIG_HOME','OPENCODE_CONFIG','OPENCODE_CONFIG_DIR','ZCODE_HOME','DSH_HOME']) delete process.env[key];
  process.env.HOME = home;
  const dir = join(home,'.pua/agents'), cwd = join(home,'workspace');
  const access = await mobileCatalog({dir, anchor, web:{}});
  t.after(async () => {
    Object.assign(process.env,original);
    await access.shutdown();
    await rm(home, {recursive:true,force:true});
  });
  const put = async (file, value) => {
    const full = join(home,file);
    await mkdir(dirname(full),{recursive:true});
    await writeFile(full,typeof value === 'string' ? value : JSON.stringify(value));
    return full;
  };
  const scan = (id, agent) => importServers({dir, access, anchor, workspaces:[cwd]}, id, agent);
  return {put, scan, access, dir, cwd, home};
}

test('the built-in pua_mcp name cannot be used for manual or native servers', async t => {
  const {put,scan,access} = await fixture(t);
  const name = 'pua_mcp';
  await assert.rejects(access.edit({name,settings:{transport:'stdio',command:'fixture'}}), /mcp-conflict/);
  const raw = JSON.stringify({mcpServers:{[name]:{command:'fixture'}}});
  const path = await put('.gemini/config/mcp_config.json',raw);
  const row = (await scan()).found.find(r => r.name === name);
  assert.equal(row.status,'unsupported');
  await assert.rejects(scan(row.id),/mcp-conflict/);
  assert.equal(await readFile(path,'utf8'),raw);
  assert.deepEqual((await access.list()).servers,[]);
});

test('native MCP sources are visible without changing grants or sending secrets to a client', async t => {
  const {put,scan,access,dir} = await fixture(t);
  const cli = {mcpServers:{chrome_devtools:{command:'/opt/node',args:['/tools/cli'],env:{PRIVATE:'hidden-value'},disabled:false},
    http:{serverUrl:'https://example.org/mcp?code=hidden-value',headers:{Authorization:'hidden-value'}}}};
  const config = await put('.gemini/config/mcp_config.json',cli);
  await put('workspace/.agents/mcp_config.json',{mcpServers:{project:{command:'one'}}});
  await put('.pi/agent/mcp.json',{mcpServers:{pi:{command:'pi'}}});
  await put('.kimi/mcp.json',{mcpServers:{k:{command:'k'}}});
  await put('.zcode/cli/config.json',{mcp:{servers:{z:{command:'z'}}}});
  await put('.claude.json',{projects:{'/tmp/project':{mcpServers:{claude:{command:'claude'}}}}});
  const {found,sources} = await scan();
  assert.deepEqual(found.map(r => r.name).sort(),['chrome_devtools','claude','http','k','pi','project','z']);
  assert.ok(found.every(r => r.status === 'ready'));
  assert.ok(sources.some(s => s.status === 'missing'));
  assert.equal(JSON.stringify({found,sources}).includes('hidden-value'),false);
  assert.deepEqual((await access.list()).servers,[]);
  assert.equal(await readFile(config,'utf8'),JSON.stringify(cli));
  const first = found.find(r => r.name === 'chrome_devtools');
  assert.deepEqual([first.transport,first.target],['stdio','node']);
  const http = found.find(r => r.name === 'http');
  assert.deepEqual([http.transport,http.target],['streamable-http','example.org']);
  await assert.rejects(scan(first.id,'codex'),/mcp-conflict/);
  await scan(first.id);
  const saved = (await access.list()).servers[0];
  assert.deepEqual(saved.agents,['acp:agy']);
  assert.equal((await access.managed())[0].settings.env.PRIVATE,'hidden-value');
  assert.deepEqual(Object.keys(JSON.parse(await readFile(config,'utf8')).mcpServers),['http']);
  const folder = join(dir,'mcp-backups');
  const backup = join(folder,(await readdir(folder))[0]);
  assert.equal((await stat(backup)).mode & 0o777,0o600);
  assert.equal(await readFile(backup,'utf8'),JSON.stringify(cli));
  await assert.rejects(scan(found.find(r=>r.name==='http').id),/mcp-conflict/);
  await scan((await scan()).found.find(r=>r.name==='http').id);
  assert.equal((await access.managed())[1].settings.headers.Authorization,'hidden-value');
});

test('project files grant the source agent, and JSONC retains comments and unrelated data', async t => {
  const {put,scan,access} = await fixture(t);
  const raw = '{// heading\n"mcp":{"one":{"type":"local","command":["one","--stdio"]},/* keep */"two":{"enabled":false},},"other":1234567890123456789,}';
  const file = await put('workspace/opencode.jsonc',raw);
  await put('workspace/.mcp.json',{mcpServers:{project:{command:'proj',cwd:'.'}}});
  const { found } = await scan();
  assert.equal(found.find(r=>r.name==='two').reason,'disabled');
  await scan(found.find(r=>r.name==='one').id);
  assert.equal(await readFile(file,'utf8'),raw.replace('"one":{"type":"local","command":["one","--stdio"]},',''));
  const project = found.find(r=>r.name==='project');
  await scan(project.id,'claude');
  assert.deepEqual((await access.list()).servers.find(s=>s.name==='project').agents,['claude']);
});

test('unreadable, empty, disabled, linked and nonportable entries stay read only', async t => {
  const {put, scan, home} = await fixture(t);
  await put('.kimi/mcp.json','{');
  await put('.gemini/config/mcp_config.json','');
  const file = await put('workspace/.agents/mcp_config.json',{mcpServers:{unsafe:{command:'test',env:{X:'{env:PRIVATE}'}},
    broken:{command:[]}, sse:{type:'sse', url:'https://example.org'}, disabled:{disabled:true,command:'run'}}});
  await symlink(file,join(home,'.claude.json'));
  const {found,sources} = await scan();
  assert.ok(found.some(r=>r.status==='unreadable'));
  assert.ok(sources.some(r=>r.status==='empty'));
  assert.ok(found.some(r=>r.reason==='symlink'));
  assert.equal(found.filter(r=>r.status==='ready').length,0);
  await assert.rejects(scan(found.find(r=>r.name==='unsafe').id),/mcp-conflict/);
});

test('DSH YAML and nested Codex project files are scanned and migrated individually', {skip:!anchor}, async t => {
  const {put, cwd, dir, access} = await fixture(t);
  await put('workspace/.git/HEAD','ref: refs/heads/main');
  await put('workspace/.codex/config.toml','model = "demo"\n[mcp_servers.demo]\ncommand = "demo"\n');
  await put('.dsh/profiles/acp/cordis.yml',
    '- name: "@deepseek-ai/dsh-mcp-manager"\n  config:\n    servers:\n      docs:\n        command: docs\n');
  const scan = id => importServers({dir, access, anchor, workspaces:[join(cwd,'sub')]},id);
  const {found} = await scan();
  assert.deepEqual(found.map(s=>s.name).sort(),['demo','docs']);
  for(const r of found) await scan(r.id);
  assert.deepEqual((await scan()).found,[]);
});

test('directory normalizes registry pages and validates transport, variables and npm compatibility on the Host', async t => {
  let response;
  let url;
  t.mock.method(globalThis,'fetch',async input => {
    url = new URL(input);
    return Response.json(response);
  });
  const cursor = 'a/b:1+two';
  response = {metadata:{nextCursor:'next'},servers:[{server:{
    name:'io.example/notes',
    remotes:[{type:'streamable-http',url:'https://example.org/{team}',
      headers:[{name:'Authorization',value:'Bearer {key}',isSecret:true}]}],
    packages:[{registryType:'oci',identifier:'container'}, {registryType:'npm',identifier:'@example/notes',version:'1.2.3',
      packageArguments:[{type:'positional',value:'serve'}], environmentVariables:[{name:'NOTES_TOKEN',isRequired:true}]},
      {registryType:'pypi',identifier:'notes',version:'1.2.3',packageArguments:[{type:'named', name:'--transport',value:'stdio'}]}],
  }}]};
  const page = await directoryPage({source:'registry',search:'小红书',cursor});
  assert.equal(url.searchParams.get('cursor'),cursor);
  assert.equal(url.searchParams.get('search'),'xiaohongshu');
  assert.equal(page.next,'next');
  const variants = page.entries[0].variants;
  assert.deepEqual(variants.map(v=>v.supported),[true,false,true,true]);
  assert.deepEqual(Object.keys(variants[0].fields),['team','key']);
  assert.equal(variants[0].fields.key.isSecret,true);
  assert.deepEqual(await directoryVariant(variants[0],{team:'a/b',key:'fixture'}),
    {transport:'streamable-http',url:'https://example.org/a%2Fb',headers:{Authorization:'Bearer fixture'}});
  await assert.rejects(directoryVariant(variants[2],{}),/mcp-required/);
  const settings = await directoryVariant(variants[2],{NOTES_TOKEN:'fixture'});
  assert.deepEqual(settings.env,{NOTES_TOKEN:'fixture'});
  assert.deepEqual(settings.args,['exec','--yes','--ignore-scripts','--','@example/notes@1.2.3','serve']);
  assert.equal(variants[3].preview.command,'python3');
  assert.deepEqual(variants[3].preview.args.slice(-2),['--transport','stdio']);
  for(const spec of [{identifier:'https://example.org/pkg'},{identifier:'pkg',environmentVariables:[{name:'NODE_OPTIONS'}]}])
    assert.equal((await directoryVariant({kind:'npm',spec:{...spec,version:'1.2.3'}})).supported,false);
  response = {objects:[{package:{name:'rednote-mcp',version:'0.1.1'}}],total:31};
  const last = await directoryPage({source:'npm',search:'rednote',cursor:'30'});
  assert.equal(url.searchParams.get('from'),'30');
  assert.equal(last.next,null);
  assert.equal(last.entries[0].variants[0].label,'rednote-mcp@0.1.1');
  response = {bin:{run:'cli.js'}};
  assert.equal((await npmSupport({identifier:'pkg',version:'1.0'})).supported,true);
  assert.equal(npmCompatible({},'arm64'),false);
  for(const bad of [{cpu:['x64']},{os:['!linux']},{os:'win32'},{libc:'musl'}])
    assert.equal(npmCompatible({...response,...bad},'arm64'),false);
});

test('TUI displays empty scans, files, retry and a partial directory when one source is offline', async () => {
  const frames = [];
  const ui = new UI(f=>frames.push(f));
  const select = async label => {
    const {menu} = frames.at(-1);
    const index = menu.rows.findIndex(r=>r.label===label);
    assert.notEqual(index,-1,label);
    ui.answer({id:menu.id,index});
    await new Promise(resolve=>setImmediate(resolve));
  };
  let count = 0;
  const app = {ui,agents:[{id:'acp:agy',label:'Antigravity'}],cwd:'/work',call:async (op, {runtime}={}) => {
    if (op==='mcp-access') return {servers:[]};
    if (runtime.action==='mcp-import') {
      assert.equal(runtime.cwd,'/work');
      ++count;
      return {found:[],sources:[
        {file:'/work/.mcp.json',agent:'claude',status:'missing'},
        {file:'/home/用户/a|b/config.toml',agent:'codex',status:'empty',count:0},
        {file:'/home/.gemini/config/mcp_config.json',agent:'acp:agy',status:'empty',count:0},
        {file:'/home/.gemini/antigravity/mcp_config.json',agent:'acp:agy',status:'missing'},
        {file:'/work/opencode.json',agent:'acp:opencode',status:'unreadable'},
        {file:'/work/.agents/mcp_config.json',agent:'acp:agy',status:'found',count:2},
        {file:'/work/.codex/config.toml',agent:'codex',status:'unreadable'},
      ]};
    }
    if (runtime.action === 'mcp-directory-sources') return {sources:directorySources};
    if (runtime.source==='registry') throw Error('offline');
    return {entries:[{id:'pkg',variants:[{kind:'npm',label:'pkg@1',supported:true}]}]};
  }};
  const cancelMenu = () => ui.answer({id:ui.active.id,cancel:true});
  const menu = mcp(app).catch(e=>assert.equal(e,cancel));
  const labels = () => frames.at(-1).menu.rows.map(row=>row.label);
  assert.deepEqual(labels(),['Servers and agent access','+ Add MCP server','Official connectors']);
  await select('Servers and agent access');
  assert.match(frames.at(-1).menu.detail,/No native/);
  await select('Scan details');
  assert.deepEqual(frames.at(-1).menu.view,{kind:'tables',tables:[[
    ['Agent','Status','Count','Configuration file'],
    ['claude','missing','—','/work/.mcp.json'],
    ['codex','empty','0','/home/用户/a|b/config.toml'],
    ['','unreadable','—','/work/.codex/config.toml'],
    ['Antigravity','empty','0','/home/.gemini/config/mcp_config.json'],
    ['','missing','—','/home/.gemini/antigravity/mcp_config.json'],
    ['','found','2','/work/.agents/mcp_config.json'],
    ['acp:opencode','unreadable','—','/work/opencode.json'],
  ]]});
  cancelMenu();
  await new Promise(resolve=>setImmediate(resolve));
  await select('Rescan');
  assert.equal(count,2);
  cancelMenu();
  await new Promise(resolve=>setImmediate(resolve));
  await select('+ Add MCP server');
  assert.deepEqual(labels(),['Online directory','Command','HTTP','Paste JSON']);
  await select('Online directory');
  assert.match(frames.at(-1).search.detail,/Unavailable · MCP Registry/);
  assert.deepEqual(frames.at(-1).search.rows.map(r=>r.label),['Refresh','pkg']);
  cancelMenu();
  await new Promise(resolve=>setImmediate(resolve));
  cancelMenu();
  await new Promise(resolve=>setImmediate(resolve));
  cancelMenu();
  await menu;
  assert.equal(parseMcpJson({mcpServers:{demo:{command:'demo'}}}).settings.command,'demo');
  assert.throws(()=>parseMcpJson({a:{command:'aa'},b:{command:'bb'}}),/mcp-invalid/);
});

test('TUI directory verifies compatibility, masks parameters and requires confirmation before adding', async () => {
  const frames = [], saved = [];
  const ui = new UI(f => frames.push(f));
  const spec = {identifier:'notes',version:'1.2.3',environmentVariables:[{name:'NOTES_TOKEN',isRequired:true}]};
  const variant = await directoryVariant({kind:'npm',spec});
  const app = {ui,agents:[],call:async (op, {runtime}={}) => {
    if (op === 'mcp-access') return {servers:[{name:'notes'}]};
    if (runtime.action === 'mcp-directory-sources') return {sources:directorySources};
    if (runtime.action === 'mcp-npm-support') return {supported:true};
    if (runtime.action === 'mcp-directory') return {entries:[{
      id:runtime.source === 'registry' ? 'example/notes' : 'notes',title:'Notes',variants:[variant],
    }]};
    assert.equal(runtime.action,'mcp');
    saved.push(runtime);
  }};
  const reply = async input => {
    ui.answer({id:ui.active.id,...input});
    await new Promise(resolve=>setImmediate(resolve));
  };
  const current = () => frames.at(-1).menu ?? frames.at(-1).search;
  const result = addMcp(app);
  await reply({index:0});
  assert.deepEqual(current().rows.map(r=>r.label), ['Refresh','example/notes']);
  await reply({value:current().rows[1].value});
  await reply({index:0});
  assert.equal(current().form.fields[1].secret,true);
  assert.equal(current().form.values.name,'notes-2');
  const values = {'param:NOTES_TOKEN':'fixture'};
  await reply({action:':save',values});
  assert.match(current().title,/third-party/);
  assert.deepEqual(saved,[]);
  await reply({index:0});
  assert.deepEqual(saved,[]);
  await reply({action:':save',values});
  await reply({index:1});
  assert.equal(await result,'notes-2');
  assert.equal(saved.length,1);
  assert.equal(saved[0].values.NOTES_TOKEN,'fixture');
  assert.equal(saved[0].variant.spec,spec);
});

test('native rows are visible next to managed servers and cancellation never changes a grant', async () => {
  const frames = [], calls = [];
  const ui = new UI(f=>frames.push(f));
  const app = {ui,agents:[{id:'acp:agy',label:'Antigravity'}],cwd:'/work',call:async (op,{runtime}={})=>{
    if (op==='mcp-access') return {servers:[{name:'hosted',agents:[]}]};
    calls.push(runtime);
    return {found:[{agent:'acp:agy',name:'chrome_devtools',status:'ready',id:'first',file:'/home/config.json',
      target:'node',transport:'stdio'}]};
  }};
  const reply = async input => {
    await new Promise(resolve=>setImmediate(resolve));
    ui.answer({id:ui.active.id,...input});
  };
  const pending = mcpServers(app,()=>assert.fail()).catch(e=>assert.equal(e,cancel));
  await reply({index:1});
  await reply({index:0});
  await reply({cancel:true});
  await pending;
  assert.match(frames[0].menu.rows[1].detail,/Native · Antigravity · ready/);
  assert.equal(frames[0].menu.rows[0].label,'hosted');
  assert.deepEqual(frames[1].menu.detailTable,[
    ['Field','Value'],['Source file','/home/config.json'],['Program','node'],
    ['Grant access to','Antigravity'],['Scope','All workspaces on this host'],
  ]);
  assert.match(frames[1].menu.detail,/Back up/);
  assert.deepEqual(calls,[{action:'mcp-import',cwd:'/work'}]);
});

test('migration confirmation names the HTTP host, project, merge target and selected agent before committing', async () => {
  let menu;
  const ui = new UI(frame => { if (frame.menu) menu = frame.menu; });
  const calls = [];
  const app = {ui,agents:[{id:'claude',label:'Claude Agent'}],cwd:'/work',call:async (op,{runtime}={})=>{
    if (op==='mcp-access') return {servers:[]};
    if (runtime.pick) { calls.push(runtime); return {name:'existing'}; }
    return {found:[{agent:'claude',name:'docs',status:'ready',id:'second',
      file:'/work/.mcp.json',project:'/work',merge:'existing',target:'example.org',transport:'streamable-http'}]};
  }};
  const reply = async index => {
    await new Promise(resolve=>setImmediate(resolve));
    ui.answer({id:ui.active.id,index});
  };
  const pending = mcp(app);
  await reply(0);
  await reply(0);
  await new Promise(resolve=>setImmediate(resolve));
  assert.deepEqual(menu.detailTable,[
    ['Field','Value'],['Source file','/work/.mcp.json'],['Server host','example.org'],
    ['Source project','/work'],['Merge into','existing'],['Grant access to','Claude Agent'],
    ['Scope','All workspaces on this host'],
  ]);
  assert.match(menu.detail,/Keep existing grants/);
  assert.deepEqual(calls,[]);
  await reply(1);
  assert.equal(await pending,'existing');
  assert.deepEqual(calls,[{action:'mcp-import',pick:'second',grant:'claude',cwd:'/work'}]);
});

test('online directory debounces both sources, ignores stale pages and cancels pending input on exit', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const frames = [], calls = [], slow = Promise.withResolvers();
  const ui = new UI(frame => frames.push(frame));
  const app = {ui, call: async (_, {runtime}) => {
    if (runtime.action === 'mcp-directory-sources') return {sources:directorySources};
    calls.push([runtime.source, runtime.search, runtime.cursor]);
    if (!runtime.search && calls.length <= 2) return slow.promise;
    return {entries: [{id: runtime.source + '-' + runtime.search, variants: [{kind:'npm', label:runtime.source}]}]};
  }};
  const flush = () => new Promise(resolve => setImmediate(resolve));
  const run = addMcp(app).catch(error => assert.equal(error, cancel));
  ui.answer({id:ui.active.id, index:0});
  await flush();
  const menu = ui.active.id;
  const type = query => App.prototype.input.call(app, {action:'menuSearch', menu, query});
  assert.equal(frames.at(-1).menu.remoteSearch, true);
  assert.equal(frames.at(-1).menu.loading, true);
  await type('飞');
  t.mock.timers.tick(350);
  await type('飞书');
  t.mock.timers.tick(399);
  assert.equal(calls.length, 2);
  t.mock.timers.tick(1);
  await flush();
  assert.deepEqual(calls.slice(2), [['registry','飞书',null],['npm','飞书',null]]);
  const current = frames.at(-1).search;
  assert.equal(current.loading, false);
  assert.deepEqual(current.rows.map(r=>r.label), ['Refresh','registry-飞书','npm-飞书']);
  slow.resolve({entries: [{id:'stale',variants:[]}]});
  await flush();
  assert.equal(frames.at(-1).search, current);
  await type('');
  await flush();
  assert.deepEqual(calls.slice(4), [['registry','',null],['npm','',null]]);
  await type('cancelled');
  ui.answer({id:menu,cancel:true});
  await flush();
  await type('obsolete menu');
  t.mock.timers.tick(500);
  assert.equal(calls.length, 6);
  ui.answer({id:ui.active.id,cancel:true});
  await run;
});

test('online directory appends by source cursor, hides duplicate packages and restores results after Back', async () => {
  const frames = [], calls = [];
  const ui = new UI(frame => frames.push(frame));
  const item = (id, label) => ({id, title:id, variants:[
    {kind:'npm', label, supported:true, spec:{identifier:label.slice(0,label.lastIndexOf('@'))}},
  ]});
  const app = {ui, call:async (_, {runtime:{source, cursor, action}}) => {
    if (action === 'mcp-directory-sources') return {sources:directorySources};
    calls.push([source, cursor]);
    if (source === 'registry') return cursor
      ? {entries:[item('io/a','a@1'), item('io/b','b@1')]}
      : {entries:[item('io/a','a@1')], next:'reg2'};
    if (!cursor) return {entries:[item('b','b@2')], next:'30'};
    if (cursor === '30') return {entries:[item('a','a@1')], next:'60'};
    return {entries:[item('c','c@3')], next:'60'};
  }};
  const run = addMcp(app).catch(error => assert.equal(error,cancel));
  const answer = async data => {
    ui.answer({id:ui.active.id, ...data});
    await new Promise(resolve => setImmediate(resolve));
  };
  const current = () => frames.at(-1).menu ?? frames.at(-1).search;
  const labels = () => current().rows.map(r=>r.label);
  await answer({index:0});
  assert.deepEqual(labels(), ['Refresh','io/a','b']);
  const selected = current().rows[2].value;
  assert.equal(current().more, true);
  const more = {action:'menuSearch', menu:ui.active.id, query:'', more:true};
  await Promise.all([App.prototype.input.call(app, more), App.prototype.input.call(app, more)]);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(calls,[['registry',null],['npm',null],['registry','reg2'],['npm','30'],['npm','60']]);
  assert.deepEqual(labels(), ['Refresh','io/a','io/b','c']);
  assert.equal(current().more, false);
  assert.equal(current().rows[2].value, selected);
  await answer({value:selected});
  assert.deepEqual(labels(), ['npm · b@1','npm · b@2']);
  await answer({cancel:true});
  assert.equal(current().selected, 2);
  await answer({value:current().rows.at(-1).value});
  assert.equal(current().title, 'c');
  await answer({cancel:true});
  assert.equal(current().selected, 3);
  assert.deepEqual(labels(), ['Refresh','io/a','io/b','c']);
  assert.equal(calls.length, 5);
  await answer({cancel:true});
  await answer({cancel:true});
  await run;
});
