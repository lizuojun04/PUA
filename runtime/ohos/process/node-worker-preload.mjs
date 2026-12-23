import { workerData } from 'node:worker_threads';
import { Readable } from 'node:stream';
import { registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';
import { installNodeWorkerPaths } from './node-worker-paths.mjs';

if (workerData?.dshOhosNodeScript?.protocol === 1) {
  const config = workerData.dshOhosNodeScript;
  if (!(config.stdin instanceof Uint8Array)) throw new TypeError('Node script batch input must be bytes');
  if (!config.streamStdin) Object.defineProperty(process, 'stdin', {
    value: Readable.from([Buffer.from(config.stdin)], { objectMode: false }), configurable: true, enumerable: true });
  installNodeWorkerPaths(config);
  if (config.inline !== undefined) {
    const { randomUUID } = await import('node:crypto');
    const inlineURL = pathToFileURL(config.inline.base + '.mjs');
    inlineURL.searchParams.set('dsh-ohos-inline', randomUUID());
    const identity = inlineURL.href;
    registerHooks({
      resolve(specifier, context, nextResolve) {
        if (specifier === 'dsh-ohos-inline:source') return { url: identity, shortCircuit: true };
        return nextResolve(specifier, context);
      },
      load(url, context, nextLoad) {
        if (url === identity) return { format: 'module', source: config.inline.source, shortCircuit: true };
        return nextLoad(url, context);
      },
    });
  }
}
Object.defineProperty(globalThis, Symbol.for('dsh.go.ohos.nodeWorker.preload'), { value: 1 });
