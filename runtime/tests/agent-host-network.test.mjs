import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { HostNetwork, networkSettings, proxyEnvironment, routedEnv, routeKey } from '../agent-host/lib/agents/network.js';
import { CliEnvironmentManager } from '../agent-host/lib/agents/cli-env.js';
import { SharedAcp } from '../agent-host/lib/agents/shared-acp.js';

async function setup(t) {
  const root = await mkdtemp(join(tmpdir(), 'pua-network-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  return root;
}

async function listen(t, fn) {
  const server = createServer(fn);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  return server;
}

test('Host route covers fetch, Node HTTP, login shell, subprocesses, bypass and Direct mode', async t => {
  const root = await setup(t);
  const before = proxyEnvironment();
  const proxy = await listen(t, (req, res) => res.end('proxied'));
  proxy.on('connect', (req, socket) => {
    socket.write('HTTP/1.1 200 Connection established\r\n\r\n');
    socket.once('data', () => socket.end('HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\nproxied'));
  });
  const local = await listen(t, (req, res) => res.end('local'));
  const httpProxy = 'http://127.0.0.1:' + proxy.address().port;
  const cli = new CliEnvironmentManager();
  const net = new HostNetwork(root, cli, () => {});
  try {
    await net.apply({mode:'manual', httpProxy, noProxy:'internal.example'});
    assert.equal((await net.read()).status.error, undefined);
    const route = await cli.resolve();
    assert.equal(route.env.HTTPS_PROXY, httpProxy);
    assert.equal(cli.cachedDelta().http_proxy, httpProxy);
    assert.match(route.env.NO_PROXY, /127\.0\.0\.1/);
    assert.equal(await (await fetch('http://test.invalid/', {signal:AbortSignal.timeout(3000)})).text(), 'proxied');
    assert.equal(await (await fetch('http://127.0.0.1:' + local.address().port)).text(), 'local');
    assert.equal(JSON.parse(await readFile(net.file)).mode, 'manual');
    await net.apply({mode:'direct'});
    const direct = await cli.resolve();
    for (const env of [process.env, direct.env, direct.delta]) {
      assert.equal(env.HTTPS_PROXY, undefined);
      assert.equal(env.http_proxy, undefined);
    }
    await net.apply({mode:'auto'});
    if (before.https_proxy || before.HTTPS_PROXY)
      assert.equal(process.env.https_proxy, before.https_proxy || before.HTTPS_PROXY);
  } finally { net.dispose(); }
  assert.deepEqual(proxyEnvironment(), before);
});

test('late proxy availability is rechecked without falling back to direct or submitting input', async t => {
  const root = await setup(t);
  const server = await listen(t, () => {});
  const port = server.address().port;
  server.close();
  await once(server, 'close');
  const cli = new CliEnvironmentManager();
  const network = new HostNetwork(root, cli, () => {});
  try {
    await network.apply({mode:'manual',httpProxy:'http://127.0.0.1:' + port});
    await assert.rejects(network.ready(), { code:'proxy-unavailable' });
    assert.equal(process.env.HTTPS_PROXY, 'http://127.0.0.1:' + port);
    server.listen(port,'127.0.0.1');
    await once(server,'listening');
    await network.ready();
    assert.equal(network.status.error, undefined);
  } finally { network.dispose(); }
  const hub = new AgentHub({dataRoot:root});
  try {
    await hub.startNetwork();
    assert.equal(hub.state.view().network.mode,'manual');
    assert.equal((await hub.network({})).settings.httpProxy, 'http://127.0.0.1:' + port);
    await hub.network({action:'apply',settings:{mode:'direct'}});
    assert.equal(hub.state.view().network.proxy,false);
  } finally { await hub.dispose(); }
});

test('manual proxy URL validation and route isolation for shared ACP', async () => {
  for (const httpProxy of ['http://user:pass@example.com', 'socks5://localhost:1','https://example.com/path','file:///tmp/x'])
    assert.throws(() => networkSettings({mode:'manual',httpProxy}), {code:'bad-request'});
  const env = routedEnv(networkSettings({mode:'manual',httpProxy:'http://localhost:1234',socksProxy:'socks5h://localhost:1234'}), {});
  assert.equal(env.all_proxy, 'socks5h://localhost:1234');
  assert.equal(routeKey(env), routeKey({...env, NO_PROXY:'localhost'}));
  const pool = new SharedAcp();
  class Connection {
    alive = true;
    async close() { this.alive=false; }
  }
  const launch = {command:'agy',args:['acp'],env};
  const first = await pool.prepare('acp:agy',launch, Connection);
  assert.equal(await pool.prepare('acp:agy',launch,Connection),first);
  const next = await pool.prepare('acp:agy',{...launch,env:{...env,https_proxy:'http://localhost:4567'}},Connection);
  assert.notEqual(next,first);
  await pool.dispose();
});

test('Markdown images use the viewer proxy and re-check redirect destinations', async t => {
  const { markdownImage, webImage } = await import('../agent-host/lib/tui/markdown-image.js');
  const seen = [];
  const proxy = await listen(t, (req, res) => {
    seen.push(req.url);
    if (!req.headers['user-agent']?.startsWith('PUA ')) return res.writeHead(403).end();
    if (req.url.endsWith('/blocked')) res.writeHead(302, { location: 'http://127.0.0.1/private' });
    else if (req.url.endsWith('/missing')) res.writeHead(404);
    else if (req.url.endsWith('/denied')) res.writeHead(403);
    else if (req.url.endsWith('/html')) res.writeHead(200, { 'content-type': 'text/html' });
    else if (req.url.endsWith('/hang')) return;
    else res.writeHead(200, { 'content-type': 'image/png' });
    res.end('image');
  });
  const settings = networkSettings({ mode: 'manual', httpProxy: 'http://127.0.0.1:' + proxy.address().port });
  const links = new Map([['', { call: async () => ({ settings }) }]]);
  const frames = [];
  const app = { id: 1, links, ui: { send: msg => frames.push(msg.markdownImage) } };
  const origin = 'http://192.0.2.1/';
  const load = async path => {
    await markdownImage(app, { draft: 1, request: 1, url: origin + path });
    return frames.at(-1);
  };
  assert.equal((await load('image')).base64, Buffer.from('image').toString('base64'));
  assert.equal((await load('blocked')).error, 'denied');
  assert.deepEqual(seen, [origin + 'image', origin + 'blocked']);
  for (const error of ['missing', 'denied', 'html']) {
    assert.equal((await load(error)).error, error === 'html' ? 'decode' : error);
  }
  await assert.rejects(webImage(new URL(origin + 'hang'), AbortSignal.timeout(100), routedEnv(settings, {})),
    { code: 'ABORT_ERR' });
});

test('only local network changes restart TUI downloads during a remote chat', async t => {
  const { markdownImage, syncImageRoute } = await import('../agent-host/lib/tui/markdown-image.js');
  const started = Promise.withResolvers();
  const old = await listen(t, () => started.resolve());
  const next = await listen(t, (_, res) => res.writeHead(200, { 'content-type': 'image/png' }).end('new'));
  let proxy = old;
  const local = { call: async () => ({ settings: networkSettings({ mode: 'manual', httpProxy: 'http://127.0.0.1:' + proxy.address().port }) }) };
  const remote = { alias: 'peer', call: () => assert.fail('session host must not receive web requests') };
  const frames = [];
  const app = { id: 1, links: new Map([['', local], ['peer', remote]]), link: remote, ui: { send: msg => frames.push(msg) } };
  const load = request => markdownImage(app, { draft: 1, request, url: 'http://192.0.2.1/preview' });
  syncImageRoute(app, local, { revision: 1 });
  frames.length = 0;
  const pending = load(1);
  await started.promise;
  syncImageRoute(app, remote, { revision: 2 });
  syncImageRoute(app, local, { revision: 1 });
  assert.deepEqual(frames, []);
  proxy = next;
  syncImageRoute(app, local, { revision: 2 });
  assert.deepEqual(frames, [{ mediaChanges: { web: true } }]);
  await pending;
  assert.equal(frames.at(-1).markdownImage.base64, undefined);
  await load(2);
  assert.equal(frames.at(-1).markdownImage.base64, Buffer.from('new').toString('base64'));
  local.closed = true;
  await load(3);
  assert.equal(frames.at(-1).markdownImage.error, 'network');
});
