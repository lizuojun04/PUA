import { createHash } from 'node:crypto';
import { setTimeout as sleep } from 'node:timers/promises';

const oauth = ['notion', 'linear', 'tencent-docs'];
const groups = new Map([
  ['feishu', 'im docs docx drive wiki sheets bitable base calendar contact task mail minutes vc search board approval'],
  ['dingtalk', 'im doc docs drive calendar contact todo attendance approval oa tables sheet mail meeting search'],
  ['wecom', 'calendar contact disk doc email meeting message sheet smartsheet smartpage pptx todo'],
  ['tencent-meeting', 'meeting contact record report control minutes'],
]);
const digest = data => createHash('sha256').update(JSON.stringify(data)).digest('hex');
const unavailable = () => new Error('connector-unavailable');
const key = id => '@deepseek-ai/dsh-' + id;

function commands(id) {
  const sections = groups.get(id).split(' ');
  return [{
    name: 'run',
    description: `Use the signed-in ${id} account. Pass an argv array, without a program or shell. Start with ["--help"] or ["${sections[0]}","--help"] to discover syntax. Available groups: ${sections.join(', ')}. No login, account changes or local file operations.`,
    inputSchema: { type: 'object', required: ['args'], additionalProperties: false,
      properties: { args: { type: 'array', minItems: 1, items: { type: 'string' } } } },
  }];
}

function allowed(id, args) {
  if (!Array.isArray(args) || !args.every(arg => typeof arg === 'string')) return false;
  if (args.length === 1 && args[0] === '--help') return true;
  if (!groups.get(id).split(' ').includes(args[0])) return false;
  const local = /^\+?(upload|download|export|import|auth|config|login|logout)$/i;
  const override = /^(?:file|path|profile|account|token|secret|password|as|domain|host|endpoint|proxy|debug|verbose|output-dir|base-url|config)$/i;
  return !args.some(arg => {
    if (/^@|=@|^--$|^-[^-]/.test(arg) || local.test(arg)) return true;
    if (!arg.startsWith('--')) return false;
    const flag = arg.slice(2).split('=')[0].replaceAll('_', '-');
    return override.test(flag) || flag.split('-').some(part => override.test(part));
  });
}

async function identity(id, runtime, signal) {
  const args = { feishu: ['status', '--verify', '--json'], dingtalk: ['status', '--format', 'json'],
    wecom: ['show'], 'tencent-meeting': ['status'] }[id];
  const { exitCode, stdout } = await runtime.options.executor.run(['auth', ...args], signal);
  if (exitCode) throw unavailable();
  if (id === 'feishu') {
    const { appId, identities: { user } } = JSON.parse(stdout);
    if (appId && user.available && user.verified && user.openId) return [appId, user.openId];
  } else if (id === 'dingtalk') {
    const user = JSON.parse(stdout);
    if (user.authenticated && user.corp_id && user.user_id) return [user.corp_id, user.user_id];
  } else if (id === 'wecom') {
    const bot = /^Bot ID:[ \t]*(\S+)[ \t]*$/m.exec(stdout)?.[1];
    if (bot && /^Status:[ \t]*authorized[ \t]*$/m.test(stdout)) return bot;
  } else {
    const user = /^[ \t]*UserName:[ \t]+(\S.*?)[ \t]*$/m.exec(stdout)?.[1];
    if (user && /^Logged in$/m.test(stdout) && !/^[ \t]*RefreshToken:[ \t]+expired\b/m.test(stdout)) return user;
  }
  throw unavailable();
}

export function officialConnectors(ctx, registry) {
  const checked = new WeakMap();
  const accounts = () => ctx.get('connectorAccounts')?.accounts;
  const accountFor = id => {
    const account = accounts()?.get(groups.has(id) ? key(id) : 'mcp:' + id);
    return account?.packageName === key(id) ? account : undefined;
  };
  const lookup = id => {
    const isCli = groups.has(id);
    const account = accountFor(id);
    if (!account) return;
    const view = account.entry();
    if (view.operation || view.display.phase !== 'connected') return;
    return isCli ? registry[Symbol.for('pua.official.cli')]?.get(key(id))
      : registry[Symbol.for('pua.official.mcp')]?.get(id);
  };

  async function revision(id, link, signal, refresh = false) {
    if (!groups.has(id)) return digest([id, link.url, link.grant]);
    const { account } = link.snapshot();
    if (!refresh && checked.has(account)) return checked.get(account);
    const check = identity(id, link, signal).then(value => digest([id, value]));
    checked.set(account, check);
    try { return await check; }
    catch (error) { checked.delete(account); throw error; }
  }

  return {
    async list() {
      const rows = await Promise.all([...oauth, ...groups.keys()].map(async id => {
        const link = lookup(id);
        if (!link) {
          const account = accountFor(id);
          if (!account) return;
          const view = account.entry();
          const pending = ['checking', 'connecting'].includes(view.display.phase) ||
            registry[Symbol.for('pua.official.cli')]?.get(key(id))?.snapshot().account.state === 'unchecked';
          if (pending) return { name: 'official_' + id, source: 'official', dsh: false, pending, available: false };
          return;
        }
        try {
          const signedIn = groups.has(id) ? link.snapshot().account : null;
          const version = await revision(id, link, AbortSignal.timeout(12000));
          if (lookup(id) === link && (!signedIn || link.snapshot().account === signedIn)) return { name: 'official_' + id, source: 'official', dsh: false,
            revision: version, available: true, settings: { id, version } };
        } catch {  }
      }));
      return rows.filter(Boolean);
    },

    async request({ id, version, method, params }, signal) {
      if (!oauth.includes(id) && !groups.has(id)) throw unavailable();
      const cli = groups.has(id);
      const account = accountFor(id);
      if (cli && registry[Symbol.for('pua.official.cli')]?.get(key(id))?.snapshot().account.state === 'unchecked') {
        account?.refresh();
      }
      let link = lookup(id);
      while (!link && (account?.entry().operation || ['checking','connecting'].includes(account?.entry().display.phase))) {
        await sleep(100, undefined, { signal });
        link = lookup(id);
      }
      const signedIn = cli && link ? link.snapshot().account : null;
      if (!link || await revision(id, link, signal, method === 'tools/call') !== version || lookup(id) !== link ||
          (cli && signedIn !== link.snapshot().account)) {
        throw unavailable();
      }
      signal.throwIfAborted();
      const op = new Map([['tools/list', 'listTools'], ['tools/call', 'callTool'], ['resources/list', 'listResources'],
        ['resources/templates/list', 'listResourceTemplates'], ['resources/read', 'readResource']]).get(method);
      if (!op) throw unavailable();
      if (!cli) {
        const result = await link.wire.run(stopped => {
          const opts = { signal: AbortSignal.any([signal, stopped]) };
          if (method.startsWith('resources/') && !link.wire.client.getServerCapabilities?.()?.resources) {
            if (method === 'resources/list') return { resources: [] };
            if (method === 'resources/templates/list') return { resourceTemplates: [] };
            throw unavailable();
          }
          return link.wire.client[op](params, opts);
        });
        if (lookup(id) !== link) throw unavailable();
        return result;
      }
      if (method === 'resources/list') return { resources: [] };
      if (method === 'resources/templates/list') return { resourceTemplates: [] };
      if (method === 'resources/read') throw unavailable();
      if (method === 'tools/list') return { tools: commands(id) };
      const args = params.arguments?.args;
      if (params.name !== 'run' || !allowed(id, args)) throw unavailable();
      const result = await link.options.executor.run(args, signal);
      if (lookup(id) !== link || signedIn !== link.snapshot().account) throw unavailable();
      const text = result.exitCode ? 'Command failed. Check the group and its --help output.' : result.stdout;
      return { isError: result.exitCode !== 0, content: [{ type: 'text', text }] };
    },
  };
}
