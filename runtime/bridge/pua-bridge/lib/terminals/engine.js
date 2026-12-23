import * as nodeModule from 'node:module';
import { dirname, isAbsolute } from 'node:path';
import { pathToFileURL } from 'node:url';

const PACKAGE = '@deepseek-ai/dsh-api-terminal-controller';

async function load(anchor) {
  const require = nodeModule.createRequire(anchor);
  const urls = ['terminal.ts', 'retention.ts', 'shells.ts'].map(name => pathToFileURL(require.resolve(`${PACKAGE}/src/${name}`)).href);
  const sources = `${dirname(urls[0])}/`;
  const hooks = nodeModule.registerHooks({
    load(url, context, next) {
      if (!url.startsWith(sources) || !url.endsWith('.ts')) return next(url, context);
      const { source } = next(url, { ...context, format: 'module' });
      return { format: 'module', source: nodeModule.stripTypeScriptTypes(String(source), { mode: 'transform' }), shortCircuit: true };
    },
  });
  try {
    const [{ BrowserTerminal }, { TerminalRetention }, { resolveShell, discoverShells }] = await Promise.all(urls.map(url => import(url)));
    return { BrowserTerminal, TerminalRetention, resolveShell, discoverShells };
  } finally { hooks.deregister(); }
}

export async function loadTerminalEngine(anchor) {
  if (typeof anchor !== 'string' || !isAbsolute(anchor)) return;
  try {
    const engine = await load(anchor);
    if (Object.values(engine).every(value => typeof value === 'function')) return engine;
  } catch {}
}
