import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export async function createFileSearch(root, config) {
  const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
  const [{ Context }, { LocalFileReferenceService }] = await Promise.all([
    load('cordis'), load('dsh-file-reference-local'),
  ]);
  const ctx = new Context();
  ctx.provide('agents', { list: () => [] });
  ctx.provide('workingDirectory', { host: () => undefined, get: () => root, ensure: async () => root });
  try {
    await ctx.plugin(LocalFileReferenceService, config).await();
    const provider = ctx.fileReferences;
    const agent = { ctx };
    return {
      config: provider.config,
      list: (query, signal) => provider.list(agent, query, signal),
      dispose: () => ctx.fiber.dispose(),
    };
  } catch (error) {
    await ctx.fiber.dispose();
    throw error;
  }
}
