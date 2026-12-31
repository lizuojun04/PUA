import { panels } from './panels.js';
import { functionOutput } from './messages.js';
import { isDeepStrictEqual } from 'node:util';
import { join } from 'node:path';
import { expandTilde, readJsonQuiet, isRecord, readTextQuiet } from '../../oauth-files.js';
import { sharedCodex, daemonEnv } from '../../codex-runtime.js';
import { inspectCodex } from '../../codex-maintenance.js';
import { codexHistory, codexImage, codexPreview } from '../../codex-preview.js';
import { catalog } from './plugins.js';
import { goalImages } from './goal-images.js';

export const policy = {
  goalImages,
  fullAccess: { id: 'full-access', description: 'Disable sandbox and approvals' },
  panels,
  queueOwner: 'adapter',
  events: {
    'codex/functionCallOutput': functionOutput,
    'codex/notice': ({ data: { method, params } }) => {
      if (method === 'mcpServer/oauthLogin/completed') return { type: 'notice',
        level: params.success ? 'info' : 'warning', text: params.name + (params.success ? ' signed in.' : ' sign-in failed.') };
      const names = { 'thread/section/changed': 'Section', 'thread/queue/changed': 'Server queue',
        'thread/attachment/updated': 'Thread attachments' };
      return { type: 'notice', level: 'info', text: names[method] + ' updated.' };
    },
    plan: { label: 'Plan' },
    'review.start': { label: 'Review', phase: 'started' },
    'review.result': { label: 'Review', phase: 'completed' },
  },
  nativePlugins: { prefix: ['plugin'], catalog, verbs: {
    list: ['list'], install: ['add', '{target}'], uninstall: ['remove', '{target}'],
    'marketplace-list': ['marketplace', 'list'],
    'marketplace-add': ['marketplace', 'add', '{target}'],
    'marketplace-update': ['marketplace', 'upgrade', '{target}'],
    'marketplace-remove': ['marketplace', 'remove', '{target}'],
  } },
  mcpTables: (data, project) => [{ project, table: data.mcp_servers }],
  mcpRemove: withoutTomlServer,
  mcpSources({ add, home, env, projects }) {
    add(join(env.CODEX_HOME || join(home, '.codex'), 'config.toml'), null, 'toml');
    for (const folder of projects) add(join(folder, '.codex/config.toml'), folder, 'toml');
  },
  detectOAuth: detectCodex,
  launchOptions(launchArgs) {
    const args = [];
    for (let i = 0; i < launchArgs.length; i++) {
      const arg = launchArgs[i];
      args.push(arg);
      if ((arg === '--sandbox' || arg === '-s') && i + 1 < launchArgs.length) {
        const mode = launchArgs[++i];
        args.push(mode, '-c', 'sandbox_mode=' + JSON.stringify(mode));
      } else if (arg.startsWith('--sandbox=')) {
        args.push('-c', 'sandbox_mode=' + JSON.stringify(arg.slice('--sandbox='.length)));
      }
    }
    return { launchArgs: args };
  },
  disposeModule: module => module?.closeAllCodexHubs?.(),
  steer: true,
  startupDiagnostic: ({ key, text }) => key === 'codex-drift' ||
    /^Codex is ignoring \d+ unrecognized configuration settings?\b/i.test(text),
  apiKeyForm: 'responses', signOutBeforeLogin: true, modeCommand: 'approvals',
  defaultModes: ['read-only', 'auto', 'full-access'],
  launch: () => ({ sharedCodex }),
  inspect: ({ login, row, env, args, module, signal }) => (login || row?.installed)
    ? inspectCodex(login ? login.executable('codex') : row.executablePath, daemonEnv(env, args), module, signal)
    : undefined,
  stop: module => module?.closeAllCodexHubs?.(),
  image: (session, id) => /#\d+$/.test(id) ? codexImage(session, id) : undefined,
  history: (events, sessionId) => codexHistory(events, sessionId),
  preview: codexPreview, previewBeforeWake: true,
  matchesReply: (through, reply) => through.startsWith('codex-turn:') && reply.attemptId?.startsWith(through.slice(11) + '#'),
  forkAnchor: (user) => user?.anchor,
};

function detectCodex(env, home) {
  const codexHome = expandTilde(env.CODEX_HOME?.trim(), home) || join(home, '.codex');
  const auth = readJsonQuiet(join(codexHome, 'auth.json'));
  if (auth && Object.keys(auth).length > 0) {
    return { status: 'ok', detail: isRecord(auth.tokens) ? 'oauth-file' : 'auth-file' };
  }
  const config = readTextQuiet(join(codexHome, 'config.toml'));
  if (config && /^\s*cli_auth_credentials_store\s*=\s*["'](?:keyring|auto)["']/mu.test(config)) {
    return { status: 'unknown', detail: 'keyring' };
  }
  return { status: 'missing' };
}

function withoutTomlServer({ parse }, raw, name) {
  let remove = false;
  const next = raw.split(/(?<=\n)/).filter(line => {
    if (/^\s*\[/.test(line)) {
      const header = line.match(/^\s*\[\s*mcp_servers\s*\.\s*["']?([\w-]+)["']?\s*[.\]]/);
      remove = header?.[1] === name;
    }
    return !remove;
  }).join('');
  const expected = parse(raw);
  delete expected.mcp_servers[name];
  const actual = parse(next);
  actual.mcp_servers ??= Object.create(null);
  if (isDeepStrictEqual(expected, actual)) return next;
}
