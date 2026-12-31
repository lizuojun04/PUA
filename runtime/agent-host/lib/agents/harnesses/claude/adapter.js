import { panels, hook, install, goal } from './operations.js';
import { refreshMcp } from './settings.js';
import { join } from 'node:path';
import { expandTilde, readJsonQuiet } from '../../oauth-files.js';
import { spawn } from 'node:child_process';
import { bundledClaude, claudeSdkInstalledVersion, useInstalledClaudeSdk } from '../../claude-sdk.js';

function locateClaude(root, located, version) {
  const sdkVersion = claudeSdkInstalledVersion(root);
  if (located?.executablePath) return {
    installed: false, cliFound: true, status: sdkVersion ? 'checking' : 'needs-component',
    executablePath: located.executablePath, source: located.source ?? 'path', offPath: Boolean(located.offPath),
    ...(version ? { version } : {}),
  };
  if (!sdkVersion) return { installed: false, cliFound: false, status: 'not-installed' };
  const bundled = bundledClaude(root);
  return { installed: false, cliFound: Boolean(bundled), status: 'checking',
    ...(bundled ? { executablePath: bundled, source: 'native', offPath: false } : {}), version: sdkVersion };
}

export const loginOptions = root => ({ fallbacks: { claude: () => bundledClaude(root()) } });
export const policy = {
  refreshMcp,
  fullAccess: {
    id: 'bypassPermissions', description: 'Bypass permission prompts',
    launch(args, full) {
      const allow = '--allow-dangerously-skip-permissions', skip = '--dangerously-skip-permissions';
      const rest = args.filter(arg => arg !== skip);
      return full && !rest.includes(allow) ? [...rest, allow] : rest;
    },
  },
  panels, events: { 'claude/hook': hook, 'claude/plugin_install': install, 'claude/active_goal': goal },
  nativePlugins: { prefix: ['plugin'], verbs: {
    list: ['list'], install: ['install', '{target}'], uninstall: ['uninstall', '{target}'],
    enable: ['enable', '{target}'], disable: ['disable', '{target}'], validate: ['validate', '{target}'],
    update: ['update', '{target}'],
    'marketplace-list': ['marketplace', 'list'],
    'marketplace-add': ['marketplace', 'add', '{target}'],
    'marketplace-update': ['marketplace', 'update', '{target}'],
    'marketplace-remove': ['marketplace', 'remove', '{target}'],
  } },
  mcpTables(data, project) {
    return [{ project, table: data.mcpServers }, ...Object.entries(data.projects ?? {})
      .map(([path, item]) => ({ project: path, table: item?.mcpServers }))];
  },
  mcpSources({ add, home, env, workspaces }) {
    add(join(env.CLAUDE_CONFIG_DIR || home, '.claude.json'));
    for (const cwd of workspaces) add(join(cwd, '.mcp.json'), cwd);
  },
  detectOAuth: detectClaude,
  launchOptions(launchArgs) {
    return {
      allowBypass: launchArgs.includes('--allow-dangerously-skip-permissions') || launchArgs.includes('--dangerously-skip-permissions'),
      configureClaudeSdk: sdk => ({
        ...sdk,
        query: input => sdk.query({
          ...input,
          options: {
            ...input.options,
            spawnClaudeCodeProcess: ({ command, args, cwd, env, signal }) =>
              spawn(command, [...args, ...launchArgs], { cwd, env, signal, stdio: 'pipe' }),
          },
        }),
      }),
    };
  },
  initialize: useInstalledClaudeSdk,
  locate: locateClaude,
  afterInstall: useInstalledClaudeSdk,
  afterRemove: module => module.useClaudeSdkModule(undefined, undefined),
  steer: true,
  startupDiagnostic: ({ text }) => /^Claude (?:CLI|Agent SDK) \S+ (?:is not validated|differs from the validated)/u.test(text),
  instructionFile: 'CLAUDE.md', apiKeyForm: 'anthropic', loginCode: 'paired', modeCommand: 'permissions',
  defaultModes: ['default', 'acceptEdits', 'plan', 'dontAsk'],
  modelLabel: raw => raw,
};

function detectClaude(env, home) {
  if (env.CLAUDE_CODE_OAUTH_TOKEN?.trim()) return { status: 'ok', detail: 'oauth-env' };
  const configDir = expandTilde(env.CLAUDE_CONFIG_DIR?.trim(), home) || join(home, '.claude');
  const creds = readJsonQuiet(join(configDir, '.credentials.json'));
  if (creds && Object.keys(creds).length > 0) return { status: 'ok', detail: 'credentials-file' };
  return { status: 'missing' };
}
