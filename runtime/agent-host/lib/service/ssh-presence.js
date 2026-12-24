import { Duplex } from 'node:stream';
import { linkHive } from '../gateway/gateway.js';
import { diagnostic, remote, withControl } from './ssh.js';

export function sshPresence(alias, controlPath, hive, status) {
  let current, retry, closed = false;
  function connect() {
    if (closed) return Promise.reject(Error('SSH disconnected'));
    if (current) return current.ready;
    clearTimeout(retry);
    const child = withControl(controlPath, () => remote(alias, 'exec "$HOME/.pua/bin/pua" peer', 'pipe'));
    const reason = diagnostic(child);
    const stream = Duplex.from({ readable: child.stdout, writable: child.stdin });
    const ready = Promise.withResolvers();
    const ended = Promise.withResolvers();
    current = { ready: ready.promise, stream };
    const timeout = setTimeout(() => stream.destroy(Error('Hive handshake timed out')), 20000);
    let forget, failure;
    child.on('error', error => stream.destroy(error));
    stream.on('error', error => { if (!['ABORT_ERR', 'ERR_STREAM_PREMATURE_CLOSE', 'EPIPE'].includes(error.code)) failure = error; });
    stream.once('close', () => {
      clearTimeout(timeout);
      forget?.();
      child.kill();
    });
    child.once('close', (code, signal) => {
      clearTimeout(timeout);
      stream.destroy();
      const detail = failure?.message || ('SSH failed (' + (signal || 'exit ' + code) + ') ' + (reason() || ''));
      ready.reject(Error(detail));
      ended.resolve(detail);
      current = undefined;
      if (!closed) {
        status?.(false);
        hive.unavailable(alias, detail);
        retry = setTimeout(start, 3000);
      }
    });
    linkHive(hive.node, stream, id => {
      clearTimeout(timeout);
      forget = hive.alias(id, alias);
      status?.(true);
      ready.resolve({ disconnected: ended.promise });
    });
    return ready.promise;
  }
  function start() {
    if (!closed) connect().catch(() => {});
  }
  return {
    start,
    connect,
    close() {
      closed = true;
      clearTimeout(retry);
      hive.unavailable(alias, null);
      current?.stream.destroy();
    },
  };
}
