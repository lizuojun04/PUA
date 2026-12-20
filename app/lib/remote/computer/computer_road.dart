// How the app gets to the agent host of a computer (docs/design/desktop.md): straight to its
// loopback on this computer, or through its gateway on a paired one. Past this the two are the
// same HTTP and WebSocket interface.

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart';

import '../host_lease.dart';
import '../ssh/local_forward.dart';
import '../ssh/ssh_transport.dart' show TunnelChannel;

/// Where the host answers, for the app: an address on this device, and the token it asks for.
class AgentsAddress {
  const AgentsAddress({required this.uri, required this.token});

  final Uri uri;
  final String token;

  /// A connection of its own: closing it closes nothing else.
  DshConnection connect() => DshConnection(
    uri,
    cookie: DshCookie(name: 'pua-auth', value: token, authority: '${uri.host}:${uri.port}'),
  );
}

abstract interface class ComputerRoad {
  /// Told when the way is gone while the link is up (a gateway session that ended).
  set onBroken(void Function(GatewayException reason)? listener);

  /// One attempt at the way to the host: [GatewayException] when the computer cannot be reached.
  Future<AgentsAddress> connectAgents();

  /// Cuts what runs over the way now, so its readers notice and try again.
  void dropConnections();

  Future<void> close();
}

/// This computer: its host is on the loopback, [place] reads where.
class LoopbackRoad implements ComputerRoad {
  LoopbackRoad(this._place);

  final Future<AgentHostPlace> Function() _place;

  @override
  set onBroken(void Function(GatewayException reason)? listener) {}

  @override
  Future<AgentsAddress> connectAgents() async {
    final place = await _place();
    return AgentsAddress(uri: _loopback(place.port), token: place.token);
  }

  @override
  void dropConnections() {}

  @override
  Future<void> close() async {}

  static Uri _loopback(int port) => Uri(scheme: 'http', host: '127.0.0.1', port: port);
}

/// A computer already paired by the desktop daemon uses its existing wire.
class DaemonRoad implements ComputerRoad {
  DaemonRoad(this._place, this.id);

  final Future<AgentHostPlace> Function() _place;
  final String id;
  Future<HostLease>? _lease;
  bool _closed = false;

  @override
  void Function(GatewayException reason)? onBroken;

  Future<HostLease> _open() async => HostLease.open(await _place(), 'computer', id);

  @override
  Future<AgentsAddress> connectAgents() async {
    if (_closed) throw const GatewayException('closed');
    final first = _lease == null;
    final pending = _lease ??= _open();
    late final HostLease lease;
    try {
      lease = await pending;
    } catch (_) {
      if (identical(_lease, pending)) _lease = null;
      rethrow;
    }
    if (!identical(_lease, pending)) throw const GatewayException('closed');
    if (first) {
      unawaited(
        lease.done.then((_) {
          if (identical(_lease, pending)) {
            _lease = null;
            onBroken?.call(const GatewayException('closed'));
          }
        }),
      );
    }
    return AgentsAddress(
      uri: Uri(scheme: 'http', host: '127.0.0.1', port: lease.address['port'] as int),
      token: lease.address['token'] as String,
    );
  }

  @override
  void dropConnections() {
    final pending = _lease;
    _lease = null;
    unawaited(pending?.then<void>((lease) => lease.close(), onError: (Object _) {}));
  }

  @override
  Future<void> close() async {
    _closed = true;
    dropConnections();
  }
}

/// A paired computer: a gateway session, and a local port for each service that ends in a stream
/// of it. The ports outlive sessions, so what is built on them stays across a reconnect.
class GatewayRoad implements ComputerRoad {
  GatewayRoad(this._dial);

  final Future<GatewaySession> Function() _dial;
  @override
  void Function(GatewayException reason)? onBroken;

  GatewaySession? _session;
  Completer<GatewaySession> _ready = Completer<GatewaySession>();
  LocalForwarder? _agents;
  bool _closed = false;

  @override
  Future<AgentsAddress> connectAgents() async {
    final session = await _dial();
    if (_closed) {
      await session.close();
      throw const GatewayException('closed');
    }
    _session = session;
    if (!_ready.isCompleted) _ready.complete(session);
    unawaited(
      session.done.then(
        (_) => _ended(session, const GatewayException('closed')),
        onError: (Object error) =>
            _ended(session, error is GatewayException ? error : GatewayException('closed', '$error')),
      ),
    );
    final forwarder = _agents ??= await LocalForwarder.bind(_open);
    return AgentsAddress(
      uri: Uri(scheme: 'http', host: '127.0.0.1', port: forwarder.port),
      token: session.host.token,
    );
  }

  void _ended(GatewaySession session, GatewayException reason) {
    if (!identical(_session, session) || _closed) return;
    _session = null;
    _ready = Completer<GatewaySession>();
    dropConnections();
    onBroken?.call(reason);
  }

  /// Waits (bounded) for a live session: the sockets a reader opens while it reconnects.
  Future<TunnelChannel> _open() async {
    final session = _session ?? await _ready.future.timeout(const Duration(seconds: 20));
    if (session.closed) throw const GatewayException('closed');
    return GatewayTunnel(session.open('agents'));
  }

  @override
  void dropConnections() {
    _agents?.dropConnections();
  }

  @override
  Future<void> close() async {
    _closed = true;
    final session = _session;
    _session = null;
    await session?.close();
    await _agents?.close();
  }
}

/// A gateway stream as the byte pipe the local forward expects.
class GatewayTunnel implements TunnelChannel {
  GatewayTunnel(this._stream);

  final GatewayStream _stream;

  @override
  Stream<Uint8List> get stream => _stream.data;

  @override
  Future<void> write(List<int> bytes) => _stream.write(bytes);

  @override
  Future<void> end() async => _stream.end();

  @override
  void destroy() => _stream.reset();
}
