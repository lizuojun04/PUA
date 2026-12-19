// Android's normal launch. Safe mode still starts the rescue profile directly.
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { mkdir, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { AgentHub } from '../agents/hub.js';
import { createAgentRoutes, AGENTS_CHANNEL_PATH } from '../agents/routes.js';
import { DshEngine } from './dsh.js';
import { mobileConnectors } from './connectors.js';
import { importServers } from './import-servers.js';
import { mobileCatalog } from './catalog.js';
import { mcpManager, updatedSettings } from './mcp-manager.js';

const opt = fileURLToPath(new URL('../../../../', import.meta.url));
const web = {
  key: '',
  async connect() {
    const sdk = await import(pathToFileURL(join(opt, 'dsh/node_modules/@deepseek-ai/dsh-web-search-deepseek/lib/index.js')));
    const provider = new sdk.DeepSeekSearchProvider(() => ({
      baseURL: sdk.DEEPSEEK_DEFAULT_BASE_URL, apiKey: web.key, model: sdk.DEEPSEEK_DEFAULT_MODEL,
      apiVersion: sdk.DEEPSEEK_DEFAULT_API_VERSION, maxTokens: sdk.DEEPSEEK_DEFAULT_MAX_TOKENS,
      maxUses: sdk.DEEPSEEK_DEFAULT_MAX_USES,
    }));
    return {
      listTools: () => ({ tools: [{ name: 'search', description: 'Search the web using DeepSeek and return sources.',
        inputSchema: { type: 'object', required: ['query'], properties: { query: { type: 'string' } } } }] }),
      async callTool({ name, arguments: args }, { signal }) {
        if (name !== 'search' || !args.query || !web.key) throw new Error('invalid-search');
        const results = await provider.search({ query: args.query }, signal);
        return { content: [{ type: 'text', text: JSON.stringify(results) }] };
      },
      close() {},
    };
  },
};

export async function createMobileHost({ dir, engine, phone, token, anchor = join(opt, 'dsh/package.json') }) {
  const origin = () => 'http://127.0.0.1:' + server.address().port;
  const connectors = await mobileConnectors({ dir, anchor, origin });
  const access = await mobileCatalog({ dir, engine, phone, web, anchor, connectors });
  access.manager = mcpManager(access, connectors);
  void access.restore().catch(() => console.error('[agents] local MCP restore failed'));
  const workspaces = new Set([process.cwd()]);
  access.observeWorkspace = cwd => workspaces.add(cwd);
  let hub;
  const send = (res, status, body) => res.writeHead(status, {
    'content-type': 'application/json', 'cache-control': 'no-store',
  }).end(JSON.stringify(body));
  const getHub = () => hub ??= new AgentHub({ dataRoot: dir, peers: [engine.driver], mcpAccess: access });
  engine.getPeers = () => getHub().peers;
  const routes = createAgentRoutes({ send, getHub });
  const owner = req => !req.headers.origin && (req.headers.authorization === 'Bearer ' + token ||
    req.headers.cookie?.split(/; */).includes('dsh-go-agents-auth=' + token));
  const waiting = new Set();
  const status = res => send(res, 200, { dsh: engine.endpoint, generation: engine.generation });
  engine.onChange = () => {
    if (!engine.endpoint) access.detach();
    else void access.onChange().catch(() => {
      if (engine.endpoint) console.error('[agents] failed to register shared tools');
    });
    for (const res of waiting) status(res); waiting.clear(); };
  let initialized = false, idle;
  async function focus(id) {
    clearTimeout(idle);
    if (id === 'dsh') return engine.start();
    if (!engine.endpoint) return;
    const { idleMinutes } = await getHub().settings();
    const check = async () => {
      if (!engine.endpoint) return;
      try {
        if (!(await engine.activity()).busy) return await engine.stop();
      } catch { if (!engine.endpoint) return; }
      idle = setTimeout(check, 30000);
      idle.unref();
    };
    idle = setTimeout(check, idleMinutes * 60000);
    idle.unref();
  }
  const server = createServer(async (req, res) => {
    try {
      if (req.method === 'GET' && /^\/mcp\/oauth\/callback\/[a-f0-9]{64}(?:\?|$)/.test(req.url) &&
          'http://' + req.headers.host === origin()) return await connectors.callback(req, res);
      if (!owner(req)) return send(res, 401, { error: 'owner-required' });
      const url = new URL(req.url, 'http://localhost');
      if (url.pathname === '/runtime' && req.method === 'POST') {
        let body = '';
        req.setEncoding('utf8');
        for await (const chunk of req) {
          body += chunk;

        }
        const request = JSON.parse(body);
        switch (request.action) {
          case 'handoff': {
            const folder = join(dir, 'handoffs');
            await mkdir(folder, { recursive: true, mode: 0o700 });
            const path = join(folder, randomBytes(16).toString('hex') + '.md');
            await writeFile(path, request.text, { mode: 0o400, flag: 'wx' });
            return send(res, 200, { path });
          }
          case 'init':
            if (typeof request.searchKey === 'string') web.key = request.searchKey;
            if (!initialized && typeof request.dsh === 'boolean') {
              initialized = true;
              if (request.dsh) await engine.start();
            }
            break;
          case 'focus': await focus(request.agent); break;
          case 'activity': return send(res, 200, engine.endpoint ? await engine.activity() : {});
          case 'start': await focus('dsh'); break;
          case 'stop': await engine.stop(); break;
          case 'connectors':
            try { return send(res, 200, await connectors.manage(request)); }
            catch { return send(res, 500, { error: 'connector-operation-failed' }); }
          case 'mcp-import': return send(res, 200, await importServers({ dir, anchor, access, workspaces }, request.pick));
          case 'mcp-update': {
            const { name, revision } = request;
            const { settings } = await access.settings(request);
            const next = await updatedSettings(settings, undefined, AbortSignal.timeout(20000));
            if (JSON.stringify(next.args) === JSON.stringify(settings.args)) return send(res, 200, { current: true });
            await access.edit({ name, revision, settings: next });
            return send(res, 200, { current: false });
          }
          case 'mcp-service': return send(res, 200, await access.service(request));
          case 'mcp-settings': return send(res, 200, await access.settings(request));
          case 'mcp': await access.edit(request); break;
          case 'wait':
            if (request.generation === engine.generation) {
              waiting.add(res);
              res.once('close', () => waiting.delete(res));
              return;
            }
            break;
          default: return send(res, 400, { error: 'invalid-action' });
        }
        return status(res);
      }
      if (!await routes.handle(req, res, url.pathname, url)) send(res, 404, { error: 'not-found' });
    } catch (error) {
      if (/^mcp-(conflict|duplicate|invalid|denied|unsupported|package|launch-failed|timeout|offline)$/.test(error.message)) {
        return send(res, 409, { error: error.message });
      }
      send(res, 500, { error: 'agent-runtime-failed' });
    }
  });
  server.on('upgrade', (req, socket, head) => {
    if (!owner(req) || req.url.split('?')[0] !== AGENTS_CHANNEL_PATH) return socket.destroy();
    routes.upgrade(req, socket, head);
  });
  return {
    server,
    async close() {
      clearTimeout(idle);
      routes.dispose();
      server.close();
      server.closeAllConnections();
      await engine.stop();
      await Promise.all([access.shutdown(), hub?.dispose() ?? access.close()]);
      await connectors.close();
    },
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  const port = Number(args[args.indexOf('--port') + 1]);
  const token = 'ag1_' + randomBytes(32).toString('base64url');
  const dir = join(process.env.DSH_HOME?.trim() || join(homedir(), '.dsh'), 'dsh-go', 'agents');
  const overlay = args.indexOf('/opt/dsh-app/phone/phone.patch.yml');
  if (overlay >= 0) args[overlay] = '/opt/dsh-app/phone/agent-presets.patch.yml';
  const engine = new DshEngine(['--import=' + join(opt, 'dsh-go/local-web.mjs'),
    join(opt, 'dsh/node_modules/@deepseek-ai/dsh/lib/bin.js'), ...args]);
  const phone = overlay >= 0 ? {
    transport: 'stdio', command: process.execPath, args: ['/opt/dsh-app/phone/relay.cjs', '/var/lib/dsh-app/phone/bridge.json'],
    env: { NODE_OPTIONS: (process.env.NODE_OPTIONS || '').split(/\s+/).filter(arg => !arg.endsWith('proot-dns.mjs')).join(' ') },
    toolCallTimeoutMs: 660000,
  } : null;
  const runtime = await createMobileHost({ dir, engine, phone, token });
  runtime.server.listen(port, '127.0.0.1', () => console.log('http://127.0.0.1:' + port + '/?token=' + token));
  for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => void runtime.close().finally(() => process.exit()));
}
