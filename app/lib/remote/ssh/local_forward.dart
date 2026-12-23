import 'dart:async';
import 'dart:io';

import 'ssh_transport.dart';

typedef TunnelOpener = Future<TunnelChannel> Function();

class LocalForwarder {
  LocalForwarder._(this._server, this._open);

  final ServerSocket _server;
  final TunnelOpener _open;
  final Set<_Pair> _pairs = {};
  final Set<Socket> _pending = {};
  bool _closed = false;

  static Future<LocalForwarder> bind(TunnelOpener open) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final forwarder = LocalForwarder._(server, open);
    server.listen(forwarder._accept, onError: (_) {});
    return forwarder;
  }

  int get port => _server.port;

  int get activeConnections => _pairs.length;

  Future<void> _accept(Socket socket) async {
    if (_closed) {
      socket.destroy();
      return;
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    _pending.add(socket);
    final TunnelChannel channel;
    try {
      channel = await _open();
    } catch (_) {
      _pending.remove(socket);
      socket.destroy();
      return;
    }
    if (!_pending.remove(socket) || _closed) {
      channel.destroy();
      socket.destroy();
      return;
    }
    final pair = _Pair(socket, channel, onDone: (p) => _pairs.remove(p));
    _pairs.add(pair);
    pair.start();
  }

  void dropConnections() {
    for (final socket in _pending) {
      socket.destroy();
    }
    _pending.clear();
    for (final pair in [..._pairs]) {
      pair.destroy();
    }
    _pairs.clear();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    dropConnections();
    await _server.close();
  }
}

class _Pair {
  _Pair(this.socket, this.channel, {required this.onDone});

  final Socket socket;
  final TunnelChannel channel;
  final void Function(_Pair) onDone;
  StreamSubscription<List<int>>? _up;
  StreamSubscription<List<int>>? _down;
  bool _done = false;

  void start() {
    _up = socket.listen(
      (bytes) {
        _up!.pause(channel.write(bytes).catchError((_) => destroy()));
      },
      onDone: () => unawaited(channel.end().catchError((_) => destroy())),
      onError: (_) => destroy(),
      cancelOnError: true,
    );
    _down = channel.stream.listen(
      socket.add,
      onDone: () async {
        try {
          await socket.flush();
        } catch (_) {}
        destroy();
      },
      onError: (_) => destroy(),
      cancelOnError: true,
    );
  }

  void destroy() {
    if (_done) return;
    _done = true;
    unawaited(_up?.cancel());
    unawaited(_down?.cancel());
    try {
      channel.destroy();
    } catch (_) {}
    socket.destroy();
    onDone(this);
  }
}
