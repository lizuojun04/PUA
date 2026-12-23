import fs from 'node:fs';
import { createHash } from 'node:crypto';
import { isMainThread } from 'node:worker_threads';

if (isMainThread && process.env.DSH_OHOS_MEASURE_LOADER === '1') {
  const original = process.dlopen;
  const emit = (record) => {
    try { fs.writeSync(2, `[dsh-ohos-loader] ${JSON.stringify(record)}\n`); }
    catch {  }
  };
  emit({ kind: 'observer-ready', node: process.version, platform: process.platform,
    noWasm: typeof WebAssembly === 'undefined',
    nativeCacheDisabled: process.env.NARB_DISABLE_NATIVE_CACHE === '1' });
  process.dlopen = function (module, filename, flags) {
    const value = Reflect.apply(original, this, arguments);
    try {
      const path = fs.realpathSync(filename);
      const sha256 = createHash('sha256').update(fs.readFileSync(path)).digest('hex');
      const diagnostic = Object.getOwnPropertyDescriptor(module.exports, 'getNativeBindingInfo')?.value;
      const info = typeof diagnostic === 'function' ? Reflect.apply(diagnostic, module.exports, []) : undefined;
      const binding = info && typeof info === 'object' ? {
        product: info.product, backend: info.backend, abi: info.abi, mode: info.mode,
      } : undefined;
      emit({ kind: 'native-load', path, sha256, binding });
    } catch {
      emit({ kind: 'observation-incomplete' });
    }
    return value;
  };
}
