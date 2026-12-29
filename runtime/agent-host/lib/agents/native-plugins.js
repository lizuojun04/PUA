import { execFile } from 'node:child_process';
import { dirname, join } from 'node:path';
import { promisify, stripVTControlCharacters } from 'node:util';
import { fallbackLocateExecutable } from './cli-env.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { AgentError } from './errors.js';
import { launchableFromFile } from './login-process.js';

const run = promisify(execFile);
const outputMiB = 16;

export function pluginManager(spec, path, env) {
  if (!spec || !path) return;
  const command = spec.program
    ? launchableFromFile(join(dirname(path), spec.program)) ??
      launchableFromFile(fallbackLocateExecutable(spec.program, {env})?.executablePath)
    : launchableFromFile(path);
  if (!command) return;
  return {
    actions: Object.entries(spec.verbs).map(([id, argv]) => ({ id, needsTarget: argv.includes('{target}') })),
    async execute(action, target) {
      if (!Object.hasOwn(spec.verbs, action)) throw new AgentError('unsupported', 'Unsupported plugin action');
      const argv = spec.verbs[action];
      if (argv.includes('{target}')) {
        if (typeof target !== 'string' || !target.trim() || /^-|\p{Cc}/u.test(target.trim()))
          throw new AgentError('bad-request', 'A valid target is required');
      }
      const args = [...command.slice(1), ...spec.prefix, ...argv.map(arg => arg === '{target}' ? target.trim() : arg)];
      try {
        const { stdout, stderr } = await run(command[0], args, {
          env: spec.extraBin ? { ...env, PATH: [env.PATH, spec.extraBin].filter(Boolean).join(':') } : env,
          cwd: env.HOME,
          timeout: 120_000,
          maxBuffer: outputMiB * 1024 * 1024,
        });
        return {output: cleanAgentDiagnostic(stripVTControlCharacters(stdout || stderr)).trim()};
      } catch (error) {
        if (error.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER')
          throw new AgentError('plugin-failed', `Plugin command output exceeds ${outputMiB} MiB`);
        throw new AgentError('plugin-failed', cleanAgentDiagnostic(stripVTControlCharacters(
          error.stderr || error.stdout || 'Plugin command failed')).trim());
      }
    },
  };
}
