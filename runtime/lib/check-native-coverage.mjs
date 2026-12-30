import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { bundledPlugins } from '../agent-host/lib/agents/harness-plugins.js';
import { adapterPolicy } from '../agent-host/lib/agents/harness-policy.js';

const agents = fileURLToPath(new URL('../agent-host/lib/agents/', import.meta.url));
const read = file => readFileSync(file, 'utf8');
const json = file => JSON.parse(read(file));
const fixtures = new URL('../tests/fixtures/native-coverage/', import.meta.url);
const sorted = values => [...new Set(values)].sort();

export function codexSchema(dir) {
  const result = {};
  for (const name of ['ClientRequest', 'ServerRequest', 'ServerNotification']) {
    result[name] = sorted(json(join(dir, name + '.json')).oneOf.map(x => x.properties.method.enum[0]));
  }
  const { ThreadItem } = json(join(dir, 'v2/ThreadReadResponse.json')).definitions;
  result.ThreadItem = sorted(ThreadItem.oneOf.map(x => x.properties.type.enum[0]));
  return result;
}

export function acpSchema(file) {
  const defs = json(file).$defs;
  return {
    methods: sorted(Object.values(defs).map(def => def['x-method']).filter(Boolean)),
    SessionUpdate: sorted(defs.SessionUpdate.oneOf.map(item => item.properties.sessionUpdate.const)),
  };
}

export function claudeSchema(file) {
  const src = read(file);
  const query = src.match(/^export declare interface Query extends [^{]+\{([\s\S]+?)^\}/m)[1];
  return {
    Query: sorted([...query.matchAll(/^    (\w+)\(/gm)].map(m => m[1])),
    SDKMessage: sorted(src.match(/^export declare type SDKMessage = ([^;]+);/m)[1].split('|').map(x => x.trim())),
  };
}

export function advertised(result) {
  const capabilities = [];
  function visit(value, prefix) {
    if (value === false || value == null) return;
    if (typeof value !== 'object' || Array.isArray(value) || !Object.keys(value).length) {
      if (prefix) capabilities.push(prefix);
      return;
    }
    for (const [name, v] of Object.entries(value)) visit(v, prefix ? prefix + '.' + name : name);
  }
  visit(result.agentCapabilities, '');
  visit(result._meta?.steering, 'steering');
  return sorted(capabilities);
}

export async function probe(id) {
  const { acp } = bundledPlugins.get(id) ?? {};
  if (!acp) throw new Error('Unknown bundled ACP adapter ' + id);
  const cwd = mkdtempSync(join(tmpdir(), 'pua-acp-'));
  const child = spawn(acp.command, acp.args, {
    cwd, stdio: ['pipe','pipe','ignore'],
    env: { HOME:cwd, PATH:process.env.PATH, ...acp.env },
  });
  try {
    const result = await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Timed out waiting for ' + id)), 30000);
      child.once('error', reject);
      child.once('exit', () => reject(new Error(id + ' exited before initialization')));
      child.stdin.on('error', reject);
      const lines = createInterface({ input: child.stdout });
      lines.on('close', () => {
        clearTimeout(timer);
        reject(new Error(id + ' closed its ACP stream before initialization'));
      });
      lines.on('line', line => {
        let msg;
        try { msg = JSON.parse(line); } catch { return; }
        if (msg.id !== 1 || msg.method) return;
        if (msg.result?.protocolVersion !== 1) reject(new Error(id + ' did not negotiate ACP 1'));
        else resolve(msg.result);
      });
      child.stdin.write(JSON.stringify({jsonrpc:'2.0', id:1, method:'initialize', params:{
        protocolVersion:1, clientCapabilities:{plan:{},subagents:{},session:{notices:{},compaction:{}},elicitation:{form:{},url:{}}},
      }}) + '\n');
    });
    return advertised(result);
  } finally {
    if (child.pid && child.exitCode == null && child.signalCode == null) {
      const stopped = once(child, 'exit');
      child.kill();
      const timer = setTimeout(() => child.kill('SIGKILL'), 2000);
      await stopped;
      clearTimeout(timer);
    }
    rmSync(cwd, { recursive: true, force: true, maxRetries: 3 });
  }
}

function installedCodex() {
  const dir = mkdtempSync(join(tmpdir(), 'pua-schema-'));
  try {
    execFileSync('codex', ['app-server', 'generate-json-schema', '--experimental', '--out', dir], { timeout: 60000 });
    return codexSchema(dir);
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

export function drift(name, expected, actual) {
  const errors = [];
  for (const key of new Set([...Object.keys(expected), ...Object.keys(actual)])) {
    const wanted = expected[key] ?? [], seen = actual[key] ?? [];
    for (const item of seen) if (!wanted.includes(item)) errors.push(name + '.' + key + ' added ' + item);
    for (const item of wanted) if (!seen.includes(item)) errors.push(name + '.' + key + ' removed ' + item);
  }
  return errors;
}

export function checkCoverage(probes = {}) {
  const errors = [], summary = [];
  const inventory = json(new URL('harnesses.json', fixtures));
  const installed = {};
  for (const [id, plugin] of bundledPlugins) {
    const policy = adapterPolicy(id);
    if (plugin.acp && !inventory.advertised[id]?.length) errors.push(id + ' missing handshake baseline');
    installed[id] = [plugin.native ?? [plugin.acp.command, ...plugin.acp.args].join(' '),
      ...(plugin.install?.packages?.map(p => p.name + '@' + p.version) ?? [plugin.install.kind]),
      ...Object.keys(policy.nativePlugins?.verbs ?? {}).map(k => 'plugin.' + k),
      ...Object.keys(policy.events ?? {}).map(k => 'event.' + k),
      ...Object.entries(policy).filter(([,v]) => typeof v === 'function').map(([k]) => k)];
    const source = join(agents, 'harnesses', plugin.slug);
    const files = readdirSync(source).filter(f => f.endsWith('.js')).map(f => read(join(source, f))).join('\n');
    for (const key of inventory.markers[id] ?? []) if (!files.includes(key)) errors.push(id + ' missing ' + key);
    summary.push(id + ' · ' + installed[id].length + ' contract entries');
  }
  errors.push(...drift('harness', inventory.adapters, installed));
  for (const [id, capabilities] of Object.entries(probes.harnesses ?? {})) {
    errors.push(...drift(id, { advertised: inventory.advertised[id] }, { advertised: capabilities }));
    summary.push(id + ' · ' + capabilities.length + ' handshake fields compared');
  }
  for (const folder of readdirSync(join(agents, 'harnesses'), { withFileTypes: true })) {
    if (folder.isDirectory() && ![...bundledPlugins.values()].some(p => p.slug === folder.name))
      errors.push(folder.name + ' did not load');
  }
  const bundle = read(join(agents, '../vendor/agent-backends/agent-backends.mjs'));
  for (const protocol of ['acp','claude','codex']) {
    const { schema, markers } = json(new URL(protocol + '.json', fixtures));
    if (probes[protocol]) errors.push(...drift(protocol, schema, probes[protocol]));
    if (protocol === 'acp') {
      for (const kind of schema.SessionUpdate) if (!markers.includes(kind)) errors.push('acp unreviewed update ' + kind);
    }
    const sources = protocol === 'acp' ? ['acp-updates.js','acp-forms.js','acp-delegates.js','acp-details.js','session-setup.js','shared-acp.js'] :
      readdirSync(join(agents,'harnesses',protocol)).filter(f => f.endsWith('.js')).map(f => 'harnesses/' + protocol + '/' + f);
    const source = [bundle, ...sources.map(f => read(join(agents, f)))].join('\n');
    for (const key of markers) if (!source.includes(key)) errors.push(protocol + ' missing ' + key);
    summary.push(protocol + ' · ' + Object.values(schema).flat().length + ' upstream names · ' +
      markers.length + ' source markers' + (probes[protocol] ? ' · compared' : ' · offline'));
  }
  return { errors, summary };
}

const suites = ['native-operations','native-adapters','native-media','native-fidelity','acp-protocol',
  'harness-streams','agent-command-registry','plugin-contract'];

export function verifyBehavior(kind, run = spawnSync) {
  const flutter = kind === 'flutter';
  const root = fileURLToPath(new URL('../../',import.meta.url));
  const env = { ...process.env };
  delete env.NODE_TEST_CONTEXT;
  const result = run(flutter ? 'flutter' : process.execPath, flutter
    ? ['test','--no-pub','-r','expanded','test/agents/interaction_panel_test.dart']
    : ['--test','--test-reporter=tap', ...suites.map(name => 'runtime/tests/' + name + '.test.mjs')],
  { cwd: flutter ? join(root,'app') : root, env, encoding:'utf8', stdio:['ignore','pipe','inherit'] });
  if (result.error) throw result.error;
  const output = result.stdout;
  const count = Number((flutter ? /\+(\d+): All tests passed!/ : /^# pass (\d+)$/m).exec(output)?.[1]);
  if (result.status !== 0 || !count || (!flutter && /^# (?:todo|skipped) [1-9]/m.test(output)))
    throw new Error(kind + ' behavior checks failed or skipped tests\n' + output);
  return kind + ' · ' + count + ' behavior checks passed';
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { values } = parseArgs({ options: {
    behavior: { type: 'boolean' }, flutter: { type: 'boolean' },
    probe: { type: 'string', multiple: true }, codex: { type: 'boolean' }, 'codex-schema': { type: 'string' }, acp: { type: 'string' }, claude: { type: 'string' },
  } });
  const harnesses = {};
  for (const id of values.probe ?? []) harnesses[id] = await probe(id);
  const { errors, summary } = checkCoverage({
    harnesses,
    acp: values.acp && acpSchema(values.acp), claude: values.claude && claudeSchema(values.claude),
    codex: values.codex ? installedCodex() : values['codex-schema'] && codexSchema(values['codex-schema']),
  });
  if (values.behavior) summary.push(verifyBehavior('host+tui'));
  if (values.flutter) summary.push(verifyBehavior('flutter'));
  console.log(summary.join('\n'));
  if (errors.length) { console.error(errors.join('\n')); process.exitCode = 1; }
}
