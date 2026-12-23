import { isAbsolute, join } from 'node:path';
import { Socket } from 'node:net';
import { closeSync } from 'node:fs';

export function loadLinuxNative({ nativeLibraryDirectory }) {
  if (typeof nativeLibraryDirectory !== 'string' || !isAbsolute(nativeLibraryDirectory)) {
    throw Object.assign(new TypeError('A published native library directory is required'), { code: 'ERR_OHOS_LINUX_NATIVE_ROOT' });
  }
  const module = { exports: {} };
  process.dlopen(module, join(nativeLibraryDirectory, 'libdsh_linux.so'));
  return Object.freeze({
    create(config) {
      const owner = module.exports.create(config);
      let socket;
      try { socket = new Socket({ fd: owner.fd, readable: true, writable: true }); }
      catch (cause) {
        try { closeSync(owner.fd); }
        catch (closeError) {
          cause.linuxFdCloseError = closeError;
          cause.linuxUnsettledFd = owner.fd;
        }
        finally { owner.requestStop(); }
        try { cause.linuxJoin = owner.join(); }
        catch (joinError) {
          cause.linuxJoin = Promise.reject(joinError);
          cause.linuxJoin.catch(() => {});
        }
        throw cause;
      }
      return Object.freeze({
        socket,
        requestStop: () => owner.requestStop(),
        join: () => owner.join(),
      });
    },
  });
}
