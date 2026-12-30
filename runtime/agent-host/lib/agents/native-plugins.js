import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { execFile, spawn } from 'node:child_process';
import { dirname, join } from 'node:path';
import { promisify, stripVTControlCharacters } from 'node:util';
import { fallbackLocateExecutable } from './cli-env.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { AgentError } from './errors.js';
import { launchableFromFile, stopOnAbort } from './login-process.js';

const run = promisify(execFile);
const plain = text => cleanAgentDiagnostic(stripVTControlCharacters(text)).trim();

async function withService(command, env, service) {
  const child = spawn(command[0], [...command.slice(1), ...service.args], {
    env: { ...env, ...service.env }, cwd: env.HOME, detached: true, stdio: ['ignore','pipe','ignore'],
  });
  const signal = AbortSignal.timeout(120000);
  const stopping = stopOnAbort(child, signal, 120000);
  try {
    await once(child,'spawn');
    for await (const line of createInterface({ input: child.stdout })) {
      const result = await service.receive(line, signal);
      if (result !== undefined) return result;
    }
  } catch (error) {
    if (error instanceof AgentError) throw error;
  } finally {
    stopping.stop();
    await stopping.done;
  }
  throw new AgentError('plugin-failed', signal.aborted ? 'Plugin service timed out' : 'Plugin service unavailable');
}

export function pluginManager(spec, path, env) {
  if (!spec || !path) return;
  const command = spec.program
    ? launchableFromFile(join(dirname(path), spec.program)) ??
      launchableFromFile(fallbackLocateExecutable(spec.program, {env})?.executablePath)
    : launchableFromFile(path);
  if (!command) return;
  async function invoke(argv, { structured, fullCatalog }) {
    const maxMiB = structured ? 32 : 16;
    const args = [...command.slice(1), ...spec.prefix, ...argv];
    try {
      return await run(command[0], args, {
        env: spec.extraBin ? { ...env, PATH: [env.PATH, spec.extraBin].filter(Boolean).join(':') } : env,
        cwd: env.HOME,
        timeout: fullCatalog ? 10 * 60_000 : 120_000,
        maxBuffer: maxMiB * 1024 * 1024,
      });
    } catch (error) {
      if (error.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER')
        throw new AgentError('plugin-failed', `Plugin command output exceeds ${maxMiB} MiB`);
      if (error.killed) throw new AgentError('plugin-failed', 'Plugin command timed out');
      throw new AgentError('plugin-failed', plain(error.stderr || (!structured && error.stdout) || 'Plugin command failed'));
    }
  }
  return {
    actions: Object.entries(spec.verbs).map(([id, argv]) => ({
      id, needsTarget: argv.includes('{target}'),
      ...(id === 'list' && spec.catalog && { catalog: spec.catalog.local ? ['all', 'local'] : ['all'] }),
    })),
    async catalog(scope) {
      return spec.catalog[scope](async argv => {
        const { stdout, stderr } = await invoke(argv, { structured: true, fullCatalog: scope === 'all' });
        try { return { data: JSON.parse(stdout), stderr }; }
        catch { throw new AgentError('plugin-failed', 'Invalid plugin catalog'); }
      });
    },
    async execute(action, target) {
      if (!Object.hasOwn(spec.verbs, action)) throw new AgentError('unsupported', 'Unsupported plugin action');
      const argv = spec.verbs[action];
      if (argv.includes('{target}')) {
        if (typeof target !== 'string' || !target.trim() || /^-|\p{Cc}/u.test(target.trim()))
          throw new AgentError('bad-request', 'A valid target is required');
      }
      const service = spec.service?.({ action, target: target?.trim() });
      if (service) return { output: plain(await withService(command, env, service)) };
      const args = argv.map(arg => arg === '{target}' ? target.trim() : arg);
      const { stdout, stderr } = await invoke(args, { fullCatalog: action === 'list' && !!spec.catalog });
      return { output: plain(stdout || stderr) };
    },
  };
}
