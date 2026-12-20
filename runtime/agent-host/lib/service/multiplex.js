import { EventEmitter } from 'node:events';
import { createInterface } from 'node:readline';

// The stream carries independent agents channels. Only this host sees its
// bearer token. Closing a view releases its subscriptions, never its session.
export function multiplex(input, output, accept) {
  const views = new Map();
  const lines = createInterface({ input, crlfDelay: Infinity });
  let next = 0,
    ended = false;
  const send = (id, value) => {
    if (ended) return;
    if (!output.write(JSON.stringify([id, value]) + '\n') && output.writableLength > 32 * 1024 * 1024) close();
  };
  function close() {
    if (ended) return;
    ended = true;
    for (const { view } of views.values()) view.close();
    views.clear();
    input.destroy();
    output.destroy();
  }
  function bind(id, view, event, deliver) {
    views.set(id, { view, deliver });
    view.on(event, (data) => send(id, data));
    view.once('close', () => {
      if (views.delete(id)) send(id, null);
    });
  }
  lines.on('line', (line) => {
    let packet;
    try {
      packet = JSON.parse(line);
    } catch {
      return;
    } // SSH site banners
    if (!Array.isArray(packet)) return;
    const [id, data] = packet;
    const entry = views.get(id);
    if (accept && data === true && !entry) {
      const channel = new EventEmitter();
      channel.send = (value) => channel.emit('reply', value);
      channel.close = () => channel.emit('close');
      bind(id, channel, 'reply', (value) => channel.emit('message', value));
      accept(channel);
    } else if (entry && data === null) {
      views.delete(id);
      entry.view.close();
    } else if (entry && typeof data === 'string') entry.deliver(data);
  });
  lines.on('close', close);
  lines.on('error', close);
  input.on('error', close);
  input.on('close', close);
  output.on('error', close);
  return {
    close,
    attach(view) {
      if (ended) throw Error('Remote PUA Host disconnected');
      const id = ++next;
      bind(id, view, 'message', (value) => view.send(value));
      send(id, true);
    },
  };
}
