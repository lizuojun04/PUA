import { callHost, findHost } from '../instance.js';
import { SERVICE_PATH } from '../service/install.js';

export function hostLabel(link) {
  return link.snapshot?.hostName || link.info?.hostName || link.alias || link.info?.hostname || 'This computer';
}

export async function connect(alias = '', host = findHost(), changed) {
  host = await host;
  if (!host) throw Error('PUA Host is offline');
  const url = new URL('/pua/client', host.url);
  if (alias.startsWith('@')) url.searchParams.set('computer', alias.slice(1));
  else if (alias) url.searchParams.set('ssh', alias);
  const ws = new WebSocket(url, { headers: { authorization: 'Bearer ' + host.token } });
  const ready = Promise.withResolvers();
  const requests = new Map();
  const catalogs = new Map();
  let state, receiveState, directoryChanged, notification;
  let next = 0,
    watch,
    hive,
    failure;
  function end(error) {
    if (failure) return;
    failure = error;
    ready.reject(error);
    hive?.(null);
    watch?.reject(error);
    for (const p of requests.values()) p.reject(error);
    requests.clear();
    ws.close();
  }
  ws.onerror = () => end(Error('Cannot connect to PUA Host'));
  ws.onclose = ({ reason }) => end(Error(reason || 'PUA Host disconnected'));
  ws.onmessage = ({ data }) => {
    const frame = JSON.parse(data);
    if (frame.op === 'ready') return ready.resolve();
    if (['notification', 'notification-open', 'notification-error'].includes(frame.op)) return notification?.(frame);
    if (frame.op === 'host-state') {
      const changed = state?.directoryRevision !== frame.directoryRevision;
      state = frame;
      if (changed) directoryChanged?.();
      return receiveState?.(frame);
    }
    if (frame.op === 'host-changed') return changed?.(frame);
    if (frame.op === 'hive') return hive?.(frame);
    if (frame.op === 'session-catalog') return catalogs.get(frame.backend)?.(frame);
    if (frame.op === 'install-progress' || frame.op === 'media-size') return requests.get(frame.requestId)?.onProgress?.(frame);
    if (frame.op === 'error') return end(Error(frame.message));
    if (!frame.id) {
      if (watch && frame.key === watch.key) {
        watch.onFrame(frame);
        if (frame.op === 'closed') {
          watch.resolve();
          watch = undefined;
        }
      }
      return;
    }
    const p = requests.get(frame.id);
    if (!p) return;
    requests.delete(frame.id);
    if (!frame.ok) return p.reject(Object.assign(Error(frame.error.message), { code: frame.error.code }));
    if (p.onFrame) {
      p.key ??= frame.result.key;
      if (watch && watch.key !== p.key) void call({ op: 'detach', key: watch.key }).catch(() => {});
      watch?.resolve();
      watch = p;
      p.onFrame(frame.result);
    } else p.resolve(frame.result ?? {});
  };
  async function call(message, onFrame, onProgress) {
    if (failure) throw failure;
    if (message.op === 'catalog-watch') {
      if (onFrame) catalogs.set(message.backend, onFrame);
      else catalogs.delete(message.backend);
      onFrame = undefined;
    }
    if (message.op === 'detach' && !message.key) {
      if (!watch) return;
      message = { ...message, key: watch.key };
      watch.resolve();
      watch = undefined;
    }
    const op = { watch: 'attach', attach: 'snapshot' }[message.op] || message.op;
    const pending = Promise.withResolvers();
    requests.set(++next, { ...pending, onFrame, onProgress, key: message.key });
    ws.send(JSON.stringify({ ...message, op, id: next, lang: 'en' }));
    return pending.promise;
  }
  await ready.promise;
  const info = await call({ op: 'info' });
  try { await call({ op: 'host-watch' }); }
  catch (error) { end(error); throw error; }
  if (!alias && host.build) {
    const status = await callHost(host, SERVICE_PATH + '?ping=1').then(r => r.json()).catch(() => null);
    if (status?.restarting) info.updatePending = true;
  }
  info.shell = alias ? info.home : process.cwd();
  return {
    alias,
    info,
    call,
    async watchHive(listener) {
      hive = listener;
      return call({ op: 'hive-watch', active: !!listener });
    },
    set notification(callback) { notification = callback; },
    set receiveState(callback) { receiveState = callback; },
    set directoryChanged(callback) { directoryChanged = callback; },
    get snapshot() { return state; },
    get preferences() { return state?.preferences; },
    get jobs() { return state?.jobs; },
    get closed() {
      return !!failure;
    },
    close() {
      end(Error('Client closed'));
    },
  };
}
