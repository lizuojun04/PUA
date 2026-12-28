import { randomBytes, timingSafeEqual } from 'node:crypto';
import { once } from 'node:events';
import manifest from '../package.json' with { type: 'json' };
import { mkdir } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createDiagnosticLog } from './diagnostic-log.js';
import { createDsh } from './dsh.js';
import { createAgentCommands } from './agents/commands.js';
import { Gateway, linkHive } from './gateway/gateway.js';
import { claimHost, DEFAULT_DATA_ROOT, lastHost } from './instance.js';
import { readAutostart, setAutostart } from './service/autostart.js';
import { readInstalled, RUNNER, SERVICE_PATH } from './service/install.js';
import { Notifications } from './notifications/service.js';
import { AgentHub } from './agents/hub.js';
import { applicationTools } from './managed/application-tools.js';
import { managedPrefix } from './agents/managed-prefix.js';
import { join } from 'node:path';
import { AGENTS_CHANNEL_PATH, createAgentRoutes, serve } from './agents/routes.js';

import { acceptUpgrade } from './ws.js';
import { Connections, openSsh, openComputer } from './service/connections.js';
import { HostDirectory, sshAlias } from './service/host-directory.js';
import { hosts } from './service/hosts.js';
import { multiplex } from './service/multiplex.js';
import { ownerActions, runtimeError } from './service/owner-actions.js';

export const VERSION = manifest.version;
const GATEWAY_PATH = '/pua/v1/gateway';
const DSH_PATH = '/pua/v1/dsh';
const COOKIE = 'pua-auth';

function send(res, status, body) {
  const bytes = Buffer.from(JSON.stringify(body));
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': bytes.length,
    'cache-control': 'no-store',
  });
  res.end(bytes);
}

async function readJson(req, limit = 4096) {
  const chunks = [];
  let bytes = 0;
  for await (const chunk of req) {
    const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    if ((bytes += buffer.length) > limit) return {};
    chunks.push(buffer);
  }
  try { return Object(JSON.parse(Buffer.concat(chunks).toString('utf8'))); } catch { return {}; }
}

function error(res, status, code, message) { send(res, status, { error: { code, message } }); }

export async function startAgentHost({ host = '127.0.0.1', port = 0, dataRoot = DEFAULT_DATA_ROOT, logger, build, hostBuild, onRestart, gateway: gatewayOptions, dsh: dshOptions, toolsAnchor } = {}) {
  await mkdir(dataRoot, { recursive: true });
  const last = await lastHost(dataRoot), lastPort = Number(last?.url?.split(':').at(-1));
  const token = last?.token ?? randomBytes(32).toString('base64url');
  const expected = Buffer.from(token);
  const matches = value => {
    const actual = Buffer.from(value ?? '');
    return actual.length === expected.length && timingSafeEqual(actual, expected);
  };
  const authenticated = req => matches(req.headers.authorization?.match(/^Bearer (.+)$/i)?.[1])
    || (req.headers.cookie ?? '').split(';').some(part => {
      const cookie = part.trim();
      return cookie.startsWith(`${COOKIE}=`) && matches(cookie.slice(COOKIE.length + 1));
    });
  const diagnosticLog = createDiagnosticLog(dataRoot, logger);
  const origin = () => 'http://127.0.0.1:' + server.address().port;
  const anchor = toolsAnchor ?? (managedPrefix && join(managedPrefix, 'pua-tools/package.json'));
  const tools = anchor && await applicationTools({ dir: dataRoot, anchor, origin });
  const hub = new AgentHub({ dataRoot, logger: diagnosticLog, appVersion: VERSION, mcpAccess: tools?.access, peers: [] });
  await hub.startNetwork();
  const directory = new HostDirectory();
  const notifications = new Notifications(dataRoot, directory);
  hub.notifications = notifications;
  const operations = createAgentCommands(hub);
  const connections = new Connections({
    ssh: alias => openSsh(alias, hub.hive, notifications, state => directory.remember(alias, state)),
    computer: async id => openComputer(gateway.computer(id), notifications, id),
  });
  const directoryChanged = () => {
    hub.state.directoryRevision++;
    hub.state.changed();
  };
  directory.subscribe(directoryChanged);
  operations.hosts = hosts(connections, directory, directoryChanged);
  const serveOwner = view => serve(view, hub, { ...ownerActions(hub, tools, gateway, view), hosts: operations.hosts });
  const streams = new Set();
  const owner = req => !req.headers.origin && matches(req.headers.authorization?.match(/^Bearer (.+)$/i)?.[1]);
  const routes = createAgentRoutes({ send, getHub: () => hub });
  const startedAt = Date.now();
  let closing, release, restarting, gateway, autostartReading;
  const dsh = tools ? { endpoint: async () => null } : createDsh({ dataRoot, ...dshOptions });

  const server = createServer((req, res) => {
    // server.close() drains only sockets already idle. A status poll in flight
    // at shutdown can otherwise reuse the same connection indefinitely.
    res.once('finish', () => {
      if (closing) server.closeIdleConnections();
    });
    void handle(req, res).catch(() => {
      if (!res.headersSent) error(res, 500, 'failed', 'agent host request failed');
      else res.destroy();
    });
  });

  async function handle(req, res) {
    let url;
    try { url = new URL(req.url, 'http://localhost'); }
    catch { return error(res, 400, 'bad-request', 'invalid request URL'); }
    if (req.method === 'GET' && url.pathname === '/' && url.searchParams.has('token')) {
      if (!matches(url.searchParams.get('token'))) return error(res, 401, 'unauthorized', 'authentication required');
      res.writeHead(303, {
        location: '/',
        'set-cookie': `${COOKIE}=${token}; Path=/; HttpOnly; SameSite=Strict`,
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
      });
      res.end();
      return;
    }
    if (tools && req.method === 'GET' && /^\/mcp\/oauth\/callback\/[a-f0-9]{64}$/.test(url.pathname) &&
        'http://' + req.headers.host === origin()) return tools.callback(req, res);
    if (!authenticated(req)) return error(res, 401, 'unauthorized', 'authentication required');
    if (closing) return error(res, 503, 'disposed', 'agent host is closing');
    if (url.pathname === '/' && (req.method === 'GET' || req.method === 'HEAD')) {
      send(res, 200, { name: 'pua-server', version: VERSION });
      return;
    }
    if (url.pathname === '/pua/connections') {
      if (!owner(req)) return error(res, 403, 'owner-required', 'owner required');
      if (req.method === 'GET') return send(res, 200, { connections: connections.list() });
      if (req.method !== 'POST') return error(res, 405, 'method-not-allowed', 'expected POST');
      const descriptor = await readJson(req);
      if (res.destroyed) return;
      try {
        const transport = await connections.acquire(descriptor, res);
        if (res.destroyed) return;
        res.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' });
        const write = frame => res.write(JSON.stringify(frame) + '\n');
        if (descriptor.foreground && transport.presence) {
          try {
            await transport.prepare(step => write({ step }));
            if (res.destroyed) return;
            write({ step: 'Handshake with Hive' });
            const { disconnected } = await transport.presence.connect();
            await directory.change({ action: 'add', record: sshAlias(descriptor.alias) });
            write({ connected: true });
            disconnected.then(reason => res.end(JSON.stringify({ error: reason }) + '\n'));
          } catch (e) { res.end(JSON.stringify({ error: e.message }) + '\n'); }
          return;
        }
        if (descriptor.kind === 'computer') void transport.channel().catch(() => notifications.connection('@' + descriptor.alias, false));
        transport.presence?.start();
        write(transport.address);
      } catch (e) { error(res, 502, 'connect-failed', e.message); }
      return;
    }
    if (url.pathname === '/pua/cli' && req.method === 'POST') {
      if (!owner(req)) return error(res, 403, 'owner-required', 'owner required');
      const message = await readJson(req, 4 * 1024 * 1024);
      try {
        if (message.op === 'hosts' && message.action === 'watch') {
          const records = await directory.read();
          if (res.destroyed) return;
          res.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' });
          const sendRows = rows => {
            if (!res.write(JSON.stringify({ records: directory.display(rows) }) + '\n') && res.writableLength > 1024 * 1024) res.destroy();
          };
          const stop = directory.subscribe(sendRows);
          streams.add(res);
          res.once('close', () => { streams.delete(res); stop(); });
          return sendRows(records);
        }
        if (message.op === 'watch') {
          const prepare = await hub.prepareAttachment(message.key);
          if (res.destroyed) return;
          const write = frame => {
            if (!res.write(JSON.stringify(frame) + '\n') && res.writableLength > 8 * 1024 * 1024) res.destroy();
            if (frame.op === 'closed') res.end();
          };
          const { detach, ...snapshot } = prepare(write);
          streams.add(res);
          res.once('close', () => { streams.delete(res); detach(); });
          res.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' });
          return write(snapshot);
        }
        if (message.op === 'hosts' && message.progress === true) {
          res.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-store' });
          res.flushHeaders();
          try {
            const result = await operations.hosts(message, step => res.write(JSON.stringify({ step }) + '\n'));
            return res.end(JSON.stringify(result) + '\n');
          } catch (e) {
            return res.end(JSON.stringify({ error: { code: e.code || 'failed', message: e.message } }) + '\n');
          }
        }
        if (!Object.hasOwn(operations, message.op)) return error(res, 400, 'unknown-op', 'unknown command');
        return send(res, 200, await operations[message.op](message) ?? {});
      } catch (e) { return error(res, 400, e.code || 'failed', e.message); }
    }
    if (url.pathname === SERVICE_PATH) return service(req, res, url);
    if (url.pathname === GATEWAY_PATH) return gateway.handle(req, res, url, { send, readJson, error });
    if (tools && url.pathname === '/runtime' && req.method === 'POST') {
      if (req.headers.origin || !matches(req.headers.authorization?.match(/^Bearer (.+)$/i)?.[1])) {
        return error(res, 403, 'owner-required', 'owner required');
      }
      try {
        const result = await tools.request(await readJson(req, 8 * 1024 * 1024));
        return send(res, 200, result);
      } catch (failure) {
        if (failure.message === 'invalid-action') return send(res, 400, { error: failure.message });
        const code = runtimeError(failure);
        return send(res, code === 'agent-runtime-failed' ? 500 : 409, { error: code });
      }
    }
    if (!tools && url.pathname === DSH_PATH) return dshRoute(req, res);
    if (!await routes.handle(req, res, url.pathname, url)) error(res, 404, 'not-found', 'no such route');
  }

  async function service(req, res, url) {
    let autostartChanged = false;
    if (req.method === 'POST') {
      const { action, autostart } = await readJson(req);
      if ((action === 'stop' || action === 'restart') && hub.busy)
        return error(res, 409, 'agent-busy', 'Finish running turns, approvals, queued messages and maintenance first');
      if (action === 'stop') res.once('close', () => { void close().catch(() => {}); });
      else if (action === 'restart' && onRestart) res.once('close', restart);
      else if (action === 'restart-idle' && onRestart) {
        if (!restarting && (hub.busy || connections.list().length))
          notifications.publish({ group: 'maintenance', agent: 'PUA', event: 'Host update pending' });
        restarting ??= setInterval(restartIfIdle, 2000);
      }
      else if (typeof autostart === 'boolean' && build) {
        try {
          await setAutostart(autostart, RUNNER);
          autostartChanged = true;
          autostartReading = undefined;
        }
        catch (failure) { return error(res, 500, failure.code === 'unsupported' ? 'unsupported' : 'failed', failure.message); }
      } else return error(res, 400, 'bad-request', 'action must be stop, restart or restart-idle, or autostart a boolean; only an installed host restarts or starts by itself');
    } else if (req.method !== 'GET') return error(res, 405, 'method-not-allowed', 'method not allowed');
    else if (url.searchParams.get('ping') === '1') {
      return send(res, 200, { v: 1, version: VERSION, ...(tools && { applicationTools: true }), build, program: process.execPath, startedAt, restarting: restarting !== undefined });
    }
    const readCurrentAutostart = () => {
      if (!build) return Promise.resolve({ supported: false, on: false });
      if (autostartChanged) return readAutostart();
      const pending = autostartReading ??= readAutostart().finally(() => {
        if (autostartReading === pending) autostartReading = undefined;
      });
      return pending;
    };
    const [installed, autostart] = await Promise.all([readInstalled(), readCurrentAutostart()]);
    send(res, 200, {
      v: 1, version: VERSION, build, program: process.execPath, startedAt, installed, restarting: restarting !== undefined,
      autostart,
    });
  }

  async function dshRoute(req, res) {
    if (req.method === 'GET') return send(res, 200, await dsh.status());
    if (req.method !== 'POST') return error(res, 405, 'method-not-allowed', 'method not allowed');
    const { action } = await readJson(req);
    if (action !== 'start' && action !== 'install') return error(res, 400, 'bad-request', 'action must be start or install');
    try { send(res, 200, await dsh[action]()); }
    catch (failure) { error(res, failure.code === 'not-installed' ? 409 : 502, failure.code ?? 'failed', failure.message); }
  }

  const restart = () => { void close({ restart: true }).then(onRestart, onRestart); };
  const restartIfIdle = () => {
    if (hub.canRestart && !connections.list().length) restart();
  };

  server.on('upgrade', (req, socket, head) => {
    const reject = status => socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
    let url;
    try { url = new URL(req.url, 'http://localhost'); }
    catch { return reject('400 Bad Request'); }
    if (!authenticated(req)) return reject('401 Unauthorized');
    if (req.headers.origin !== undefined && req.headers.origin !== `http://${req.headers.host}`) return reject('403 Forbidden');
    if (['/pua/client', '/pua/relay', '/pua/peer'].includes(url.pathname)) {
      if (!owner(req) || closing) return reject('403 Forbidden');
      streams.add(socket);
      socket.once('close', () => streams.delete(socket));
      if (url.pathname === '/pua/client') {
        const view = acceptUpgrade(req, socket, head, { maxMessage: 16 * 1024 * 1024 });
        if (!view) return;
        const kind = url.searchParams.has('computer') ? 'computer' : 'ssh';
        const alias = url.searchParams.get(kind);
        if (!alias) return serveOwner(view);
        // The GUI may write its first request immediately after the WS upgrade.
        socket.pause();
        const early = [];
        const hold = text => early.push(text);
        view.on('message', hold);
        connections.acquire({ kind, alias }, socket).then(link => link.channel()).then(async channel => {
          if (kind === 'ssh') await directory.change({ action: 'add', record: sshAlias(alias) });
          if (socket.destroyed || view.closed) return;
          view.off('message', hold);
          channel.attach(view);
          for (const text of early) view.emit('message', text);
          socket.resume();
        }).catch(e => {
          view.send(JSON.stringify({ op: 'error', message: e.message }));
          view.close();
        });
        return;
      }
      socket.write('HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: pua-hive\r\n\r\n');
      if (head.length) socket.unshift(head);
      if (url.pathname === '/pua/relay') return multiplex(socket, socket, serveOwner);
      return linkHive(hub.node, socket);
    }
    if (url.pathname !== AGENTS_CHANNEL_PATH) return reject('404 Not Found');
    routes.upgrade(req, socket, head);
  });

  const listen = async at => { server.listen(at, host); await once(server, 'listening'); };
  if (port === 0 && lastPort > 0) await listen(lastPort).catch(() => listen(0));
  else await listen(port);

  const close = ({ restart = false } = {}) => closing ??= (async () => {
    clearInterval(restarting);
    for (const stream of streams) stream.destroy();
    notifications.dispose();
    connections.close();
    routes.dispose();
    gateway?.close();
    const stopped = new Promise((resolve, reject) => server.close(failure => failure ? reject(failure) : resolve()));
    try { await Promise.all([hub.dispose().finally(() => tools?.close()).finally(() => diagnosticLog.close()), stopped]); }
    finally { if (!restart) await release?.(); }
  })();

  const address = server.address();
  const hostname = address.family === 'IPv6' ? `[${address.address}]` : address.address;
  const local = { '0.0.0.0': '127.0.0.1', '::': '[::1]' }[address.address] ?? hostname;
  try {
    gateway = new Gateway({
      hostName: hub.state.name, presence: hub.hive,
      dataRoot, version: VERSION, token: () => token, node: () => hub.node, dsh, logger: diagnosticLog,
      target: () => ({ host: local.replace(/^\[|\]$/g, ''), port: address.port }),
      ...process.env.PUA_GATEWAY_HOST ? { listen: { host: process.env.PUA_GATEWAY_HOST } } : {}, ...gatewayOptions,
    });
    gateway.on('change', directoryChanged);
    hub.hive.cachedName = alias => directory.name(alias);
    hub.hive.subscribe(({ devices }) => {
      for (const [alias, id] of hub.hive.aliases) {
        const remote = devices.find(row => row.id === id);
        if (remote) directory.remember(alias, { hostId: id, hostName: remote.name });
      }
      gateway.updateNames(devices);
    });
    notifications.gateway = gateway;
    release = await claimHost(dataRoot, { v: 1, client: 1, url: `http://${local}:${address.port}`, token, pid: process.pid, version: VERSION, build, hostBuild, program: process.execPath });
  } catch (failure) {
    await close();
    throw failure;
  }
  return { url: `http://${hostname}:${address.port}/?token=${token}`, close, gateway, dsh };
}
