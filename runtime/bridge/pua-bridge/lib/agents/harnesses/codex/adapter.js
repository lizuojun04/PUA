import { join } from 'node:path';
import { expandTilde, readJsonQuiet, isRecord, readTextQuiet } from '../../oauth-files.js';
import { sharedCodex, daemonEnv } from '../../codex-runtime.js';
import { inspectCodex } from '../../codex-maintenance.js';
import { codexImage, codexPreview } from '../../codex-preview.js';

export const policy = {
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
    ? inspectCodex(login ? login.codexFile() : row.executablePath, daemonEnv(env, args), module, signal)
    : undefined,
  stop: module => module?.closeAllCodexHubs?.(),
  image: (session, id) => /#\d+$/.test(id) ? codexImage(session, id) : undefined,
  preview: codexPreview, previewBeforeWake: true,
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
