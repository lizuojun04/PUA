import { EventEmitter } from 'node:events';
import { Feed } from '../hive/feed.js';
import { MAX_LOG, compactHistory, logOf, notesOf, retain } from '../agents/session-history.js';

// All caches belong to one SSH relay. Losing that relay drops every projection.
// Only read streams are shared. Mutations and progress stay on the caller's wire.
export function sharedViews(channel, onHostState) {
  const sessions = new Map(), watches = new Map(), reads = new Map();
  function connect(push, lost) {
    const wire = new EventEmitter(), requests = new Map();
    let seq = 0;
    wire.send = text => {
      const frame = JSON.parse(text);
      if (frame.id == null) return push(frame, text);
      requests.get(frame.id)?.(frame);
      requests.delete(frame.id);
    };
    wire.close = () => { wire.emit('close'); lost(); };
    channel.attach(wire);
    return {
      call(message, reply) {
        const id = ++seq;
        requests.set(id, reply);
        wire.emit('message', JSON.stringify({ ...message, id }));
      },
      end() { wire.emit('close'); },
    };
  }

  function subscribe(view, message) {
    const key = message.op === 'host-watch' ? message.op : JSON.stringify([message.backend, message.cwd]);
    let watch = watches.get(key);
    if (message.active === false) {
      leave(watches, key, view);
      view.reply(message, { ok: true, result: {} });
      return;
    }
    if (!watch) {
      const clients = new Map();
      const wire = connect((frame, text) => {
        if (frame.op !== 'host-state' && frame.op !== 'session-catalog') return;
        if (frame.op === 'host-state') onHostState?.(frame);
        watch.last = text;
        for (const client of clients.keys()) client.send(text);
      }, () => { for (const client of clients.keys()) client.close(); });
      watch = { clients, wire };
      watches.set(key, watch);
      clients.set(view, [message]);
      wire.call(message, response => {
        watch.response = response;
        for (const [client, pending] of clients) {
          for (const request of pending) client.reply(request, response);
          pending.length = 0;
        }
        if (!response.ok) { watches.delete(key); wire.end(); }
      });
    } else {
      if (!watch.clients.has(view)) watch.clients.set(view, []);
      if (watch.last) view.send(watch.last);
      if (watch.response) view.reply(message, watch.response);
      else watch.clients.get(view).push(message);
    }
  }

  function leave(groups, key, view) {
    const group = groups.get(key);
    const pending = group?.clients.get(view);
    if (!pending) return;
    group.clients.delete(view);
    for (const request of pending) view.fail(request, 'attachment-cancelled', 'Subscription cancelled');
    if (group.clients.size) return;
    groups.delete(key);
    group.wire.end();
  }

  function join(view, request, key, metadata) {
    let group = sessions.get(key);
    if (!group) {
      const clients = new Map();
      const feed = new Feed({ maxEntries: MAX_LOG });
      const append = events => { for (const event of events) retain(group, feed.append(event, notesOf(event)), event); };
      const wire = connect((frame, text) => {
        if (frame.key !== key) return;
        if (frame.op === 'events') append(frame.events);
        for (const client of clients.keys()) client.send(text);
        if (frame.op === 'closed') {
          sessions.delete(key);
          if (!group.reloading) wire.end();
        }
      }, () => { for (const client of clients.keys()) client.close(); });
      group = { wire, clients, feed, retained: new Map() };
      sessions.set(key, group);
      clients.set(view, [request]);
      wire.call({ op: 'attach', key, thin: true, deferCatalog: request.deferCatalog }, response => {
        if (response.ok) {
          group.instance = response.result.instanceId;
          append(response.result.events);
        } else {
          sessions.delete(key);
          wire.end();
        }
        for (const [client, pending] of clients) {
          for (const request of pending) client.reply(request, response);
          pending.length = 0;
        }
      });
      return;
    }
    if (!group.instance) {
      if (!group.clients.has(view)) group.clients.set(view, []);
      group.clients.get(view).push(request);
      return;
    }
    // A late reader needs current capabilities, submissions and turn state. The
    // authoritative Host returns those without resending its entire event log.
    const replay = response => {
      if (!response.ok) return view.reply(request, response);
      if (sessions.get(key) !== group || response.result.instanceId !== group.instance) {
        return view.fail(request, 'attachment-cancelled', 'The session changed during attachment');
      }
      group.clients.set(view, []);
      const events = compactHistory(logOf(group), group.instance);
      view.reply(request, { ok: true, result: { ...response.result, events } });
    };
    if (metadata) replay(metadata);
    else {
      view.joining.set(key, request);
      view.call({ ...request, feed: true }, response => {
        if (view.joining.get(key) !== request) return view.fail(request, 'attachment-cancelled', 'Attachment cancelled');
        view.joining.delete(key);
        replay(response);
      });
    }
  }

  return {
    close: channel.close,
    attach(socket) {
      // Keep the private pipe transparent (including Hive frames and progress IDs).
      const wire = new EventEmitter(), pending = new Map();
      let seq = 0;
      const view = {
        joining: new Map(),
        send: text => socket.send(text),
        close: () => socket.close(),
        reply: ({ id }, frame) => socket.send(JSON.stringify({ ...frame, id })),
        fail: (request, code, message) => view.reply(request, { ok: false, error: { code, message } }),
        call(message, reply) {
          const id = 'relay-' + ++seq;
          pending.set(id, reply);
          wire.emit('message', JSON.stringify({ ...message, id }));
        },
      };
      wire.close = view.close;
      wire.send = text => {
        const frame = JSON.parse(text);
        if (!pending.has(frame.id)) return socket.send(text);
        const reply = pending.get(frame.id);
        pending.delete(frame.id);
        reply(frame);
      };
      channel.attach(wire);
      socket.once('close', () => {
        wire.emit('close');
        for (const key of sessions.keys()) leave(sessions, key, view);
        for (const key of watches.keys()) leave(watches, key, view);
      });
      socket.on('message', text => {
        let msg;
        try { msg = JSON.parse(text); } catch { return socket.close(1002, 'Invalid channel message'); }
        if (!msg || typeof msg !== 'object') return socket.close(1002, 'Invalid channel message');
        const { op, key, id, ...args } = msg;
        if (op === 'catalog-watch' || op === 'host-watch') return subscribe(view, msg);
        if (op === 'open' && !msg.feed) {
          return view.call({ ...msg, feed: true }, response => {
            if (!response.ok) return view.reply(msg, response);
            join(view, msg, response.result.key, response);
          });
        }
        if (op === 'attach' && !msg.feed) return join(view, msg, key);
        if (op === 'detach') view.joining.delete(key);
        if (op === 'detach' && sessions.has(key)) {
          leave(sessions, key, view);
          return view.reply(msg, { ok: true, result: {} });
        }
        if (op === 'session-reload' && sessions.get(key)?.clients.has(view)) {
          const group = sessions.get(key);
          if (group.clients.size > 1) return view.fail(msg, 'session-busy', 'Other clients are attached');
          group.reloading = true;
          return group.wire.call(msg, response => {
            group.reloading = false;
            view.reply(msg, response);
            if (sessions.get(key) !== group) group.wire.end();
          });
        }
        if (op === 'list' || op === 'tool-detail' || (op === 'sessions' && !msg.cached)) {
          const tag = JSON.stringify([op, key, args]);
          if (reads.has(tag)) return reads.get(tag).push([view, msg]);
          const readers = [[view, msg]];
          reads.set(tag, readers);
          const shared = connect(() => {}, () => { for (const [client] of readers) client.close(); });
          shared.call(msg, response => {
            reads.delete(tag);
            shared.end();
            for (const [client, request] of readers) client.reply(request, response);
          });
          return;
        }
        wire.emit('message', text);
      });
    },
  };
}
