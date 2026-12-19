// Android's normal launch. Safe mode still starts the rescue profile directly.
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { AgentHub } from '../agents/hub.js';
import { createAgentRoutes, AGENTS_CHANNEL_PATH } from '../agents/routes.js';
import { mobileHarnesses } from './harnesses.js';
import { applicationTools } from './application-tools.js';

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

export async function createMobileHost({ dir, adapters = [], phone, token, anchor = join(opt, 'dsh/package.json') }) {
  const origin = () => 'http://127.0.0.1:' + server.address().port;
  const tools = await applicationTools({ dir, anchor, origin, phone, web });
  const access = tools.access;
  let generation = 0;
  const send = (res, status, body) => res.writeHead(status, {
    'content-type': 'application/json', 'cache-control': 'no-store',
  }).end(JSON.stringify(body));
  const hub = new AgentHub({ dataRoot: dir, adapters, peers: [], mcpAccess: access, onExtensionChange });
  const getHub = () => hub;
  const routes = createAgentRoutes({ send, getHub });
  const owner = req => !req.headers.origin && (req.headers.authorization === 'Bearer ' + token ||
    req.headers.cookie?.split(/; */).includes('dsh-go-agents-auth=' + token));
  const waiting = new Set();
  const status = res => send(res, 200, { extensions: hub.extensions(), generation });
  function onExtensionChange() {
    generation++;
    for (const res of waiting) status(res);
    waiting.clear();
  }
  let initialized = false;
  const server = createServer(async (req, res) => {
    try {
      if (req.method === 'GET' && /^\/mcp\/oauth\/callback\/[a-f0-9]{64}(?:\?|$)/.test(req.url) &&
          'http://' + req.headers.host === origin()) return await tools.callback(req, res);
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
          case 'init':
            if (typeof request.searchKey === 'string') web.key = request.searchKey;
            if (!initialized && typeof request.agent === 'string') {
              initialized = true;
              // A failed optional settings surface must leave the agent channel reachable.
              await hub.focus(request.agent).catch(() => console.error('[agents] settings unavailable'));
            }
            break;
          case 'focus': await hub.focus(request.agent); break;
          case 'wait':
            if (request.generation === generation) {
              waiting.add(res);
              res.once('close', () => waiting.delete(res));
              return;
            }
            break;
          default: return send(res, 200, await tools.request(request));
        }
        return status(res);
      }
      if (!await routes.handle(req, res, url.pathname, url)) send(res, 404, { error: 'not-found' });
    } catch (error) {
      if (error.message === 'invalid-action') return send(res, 400, { error: error.message });
      if (error.message === 'connector-operation-failed') return send(res, 500, { error: error.message });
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
      routes.dispose();
      server.close();
      server.closeAllConnections();
      await hub.dispose();
      await tools.close();
    },
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  const port = Number(args[args.indexOf('--port') + 1]);
  const token = 'ag1_' + randomBytes(32).toString('base64url');
  const dir = join(process.env.DSH_HOME?.trim() || join(homedir(), '.dsh'), 'dsh-go', 'agents');
  const overlay = args.indexOf('/opt/dsh-app/phone/phone.patch.yml');
  const adapters = await mobileHarnesses(opt, args, dir);
  const phone = overlay >= 0 ? {
    transport: 'stdio', command: process.execPath, args: ['/opt/dsh-app/phone/relay.cjs', '/var/lib/dsh-app/phone/bridge.json'],
    env: { NODE_OPTIONS: (process.env.NODE_OPTIONS || '').split(/\s+/).filter(arg => !arg.endsWith('proot-dns.mjs')).join(' ') },
    toolCallTimeoutMs: 660000,
  } : null;
  const runtime = await createMobileHost({ dir, adapters, phone, token });
  runtime.server.listen(port, '127.0.0.1', () => console.log('http://127.0.0.1:' + port + '/?token=' + token));
  for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => void runtime.close().finally(() => process.exit()));
}
