import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../../l10n/l10n.dart';
import '../link_status.dart';

class RelayAuthProvider {
  const RelayAuthProvider({required this.id, required this.displayName});

  final String id;

  final String displayName;

  @override
  String toString() => 'RelayAuthProvider($id)';
}

class RelayUser {
  const RelayUser({required this.id, required this.displayName, this.provider});

  final String id;
  final String displayName;

  final String? provider;
}

enum RelayTrust {
  pinned,

  unpinned,

  keyChanged,

  unknown,
}

class RelayHost {
  const RelayHost({
    required this.id,
    required this.name,
    required this.online,
    this.platform,
    this.harnessVersion,
    this.fingerprint,
    this.trust = RelayTrust.pinned,
  });

  final String id;

  final String name;
  final bool online;

  final String? platform;
  final String? harnessVersion;

  final String? fingerprint;
  final RelayTrust trust;

  String get subtitle {
    final parts = <String>[
      if (platform case final p? when p.isNotEmpty) platformLabel(p),
      if (harnessVersion case final v? when v.isNotEmpty) 'Harness $v',
    ];
    return parts.isEmpty ? (online ? appL10n.remoteOnline : appL10n.remoteOffline) : parts.join(' · ');
  }

  static String platformLabel(String raw) => switch (raw.toLowerCase()) {
    'darwin' || 'macos' || 'mac' => 'macOS',
    'linux' => 'Linux',
    'win32' || 'windows' => 'Windows',
    _ => raw,
  };
}

class RelayLoginSession {
  RelayLoginSession({required this.loginUrl, required this.completed, this._onCancel});

  final Uri loginUrl;

  final Future<RelayUser> completed;
  final void Function()? _onCancel;

  void cancel() => _onCancel?.call();
}

enum RelayConnectionState { connecting, handshaking, connected, reconnecting, failed, disconnected }

typedef RelayStateCallback = void Function(RelayConnectionState state, HostLinkError? error);

abstract class RelayBackend {
  bool get available;

  String get serverLabel;

  Future<RelayUser?> currentUser();

  Future<List<RelayAuthProvider>> loginProviders();

  Future<RelayLoginSession> login({String? providerId});

  Future<RelayUser> loginWithPassword(String email, String password);

  Future<void> logout();

  Future<List<RelayHost>> listHosts({bool refresh = false});

  void approveHost(RelayHost host);

  Future<void> forgetHost(RelayHost host);

  bool reconnect(DshClient client);

  Future<bool> probe(DshClient client);

  RelayPath? pathOf(DshClient client);

  Future<DshClient> connectHost(RelayHost host, {RelayStateCallback? onState});
}

abstract interface class RelayNetworkBackend {
  RemoteNetworkStatus? networkOf(DshClient client);
  Future<RemoteNetworkStatus?> inspectNetwork(DshClient client);
}

class UnavailableRelayBackend implements RelayBackend {
  const UnavailableRelayBackend();

  static HostLinkError get _error => HostLinkError(HostLinkErrorKind.unavailable, appL10n.remoteUnavailable);

  @override
  bool get available => false;

  @override
  String get serverLabel => 'dsh.r2049.cn';

  @override
  Future<RelayUser?> currentUser() async => null;

  @override
  Future<List<RelayAuthProvider>> loginProviders() async => const [];

  @override
  Future<RelayLoginSession> login({String? providerId}) => Future.error(_error);

  @override
  Future<RelayUser> loginWithPassword(String email, String password) => Future.error(_error);

  @override
  Future<void> logout() async {}

  @override
  Future<List<RelayHost>> listHosts({bool refresh = false}) async => const [];

  @override
  void approveHost(RelayHost host) {}

  @override
  Future<void> forgetHost(RelayHost host) async {}

  @override
  bool reconnect(DshClient client) => false;

  @override
  Future<bool> probe(DshClient client) async => true;

  @override
  RelayPath? pathOf(DshClient client) => null;

  @override
  Future<DshClient> connectHost(RelayHost host, {RelayStateCallback? onState}) => Future.error(_error);
}

class RelayHostLink implements HostLink, NetworkInspectableHostLink {
  RelayHostLink({
    required this.backend,
    required this.hostId,
    required this.resolveHost,
    Stream<void>? kicks,
    Backoff? backoff,
  }) : _backoff = backoff ?? Backoff() {
    _kickSub = kicks?.listen((_) => kick());
  }

  final RelayBackend backend;
  final String hostId;

  final Future<RelayHost?> Function() resolveHost;
  final Backoff _backoff;

  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();
  StreamSubscription<void>? _kickSub;
  HostLinkStatus _status = HostLinkStatus.idle;
  DshClient? _client;
  Future<DshClient>? _opening;
  bool _closed = false;
  Future<RemoteNetworkStatus?>? _networkInspection;
  int _networkEpoch = 0;

  bool _published = false;
  int _attempt = 0;

  @override
  HostLinkStatus get status => _status;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  @override
  DshClient? get currentClient => _status.isConnected ? _client : null;

  void _emit(HostLinkStatus next) {
    if (_closed) return;
    _status = next;
    _statuses.add(next);
  }

  @override
  Future<DshClient> open() {
    if (_closed) return Future.error(StateError('link closed'));
    final client = currentClient;
    if (client != null) return Future.value(client);
    return _opening ??= _run().whenComplete(() => _opening = null);
  }

  Future<DshClient> _run() async {
    _backoff.reset();
    var last = HostLinkError(HostLinkErrorKind.other, appL10n.commonConnectionFailed, retryable: true);
    while (!_closed) {
      try {
        return await _connectOnce();
      } on HostLinkError catch (e) {
        last = e;
      } catch (e) {
        last = HostLinkError(HostLinkErrorKind.other, appL10n.commonConnectionFailed, detail: '$e', retryable: true);
      }
      if (_closed || !last.retryable || _backoff.exhausted) break;
      final delay = _backoff.next();
      _emit(
        HostLinkStatus(
          HostLinkPhase.reconnecting,
          attempt: _backoff.attempt,
          error: last,
          nextRetryAt: DateTime.now().add(delay),
        ),
      );
      await _delay.wait(delay);
    }
    _emit(HostLinkStatus(HostLinkPhase.failed, error: last));
    throw last;
  }

  Future<DshClient> _connectOnce() async {
    final attempt = ++_attempt;
    if (!backend.available) {
      throw HostLinkError(HostLinkErrorKind.unavailable, appL10n.remoteUnavailable);
    }
    _emit(_status.withStep(HostLinkStep.connect));
    final host = await resolveHost();
    if (_closed) throw StateError('link closed');
    if (host == null) {
      throw HostLinkError(HostLinkErrorKind.notLoggedIn, appL10n.remoteErrHostNotFound);
    }
    if (!host.online) {
      throw HostLinkError(HostLinkErrorKind.hostOffline, appL10n.remoteErrHostOffline, retryable: true);
    }
    final previous = _client;
    _client = null;
    if (previous != null) unawaited(previous.close().catchError((_) {}));
    (RelayConnectionState, HostLinkError?)? latestState;
    final client = await backend.connectHost(
      host,
      onState: (state, error) {
        if (attempt != _attempt) return;
        latestState = (state, error);
        _onRelayState(state, error);
      },
    );
    if (_closed) {
      await client.close();
      throw StateError('link closed');
    }
    _client = client;
    if (latestState case (final state, final error)
        when state == RelayConnectionState.reconnecting ||
            state == RelayConnectionState.failed ||
            state == RelayConnectionState.disconnected) {
      _onRelayState(state, error);
    } else {
      _emit(_connected(client));
    }
    if (_published) _clients.add(client);
    _published = true;
    return client;
  }

  void _onRelayState(RelayConnectionState state, HostLinkError? error) {
    _networkEpoch++;
    final opened = _client != null;
    switch (state) {
      case RelayConnectionState.connecting:
        if (!opened) _emit(_status.withStep(HostLinkStep.connect));
      case RelayConnectionState.handshaking:
        if (!opened) _emit(_status.withStep(HostLinkStep.login));
      case RelayConnectionState.connected:
        if (opened) _emit(_connected(_client!));
      case RelayConnectionState.reconnecting:
        if (opened) {
          _reconnects++;
          _emit(HostLinkStatus(HostLinkPhase.reconnecting, attempt: _reconnects, error: error));
        }
      case RelayConnectionState.failed:
        if (opened) {
          _emit(
            HostLinkStatus(
              HostLinkPhase.failed,
              error: error ?? HostLinkError(HostLinkErrorKind.other, appL10n.remoteConnectionStopped),
            ),
          );
        }
      case RelayConnectionState.disconnected:
        _client = null;
        _emit(HostLinkStatus.idle);
    }
    if (state == RelayConnectionState.connected) _reconnects = 0;
  }

  int _reconnects = 0;

  HostLinkStatus _connected(DshClient client) {
    final network = backend is RelayNetworkBackend ? (backend as RelayNetworkBackend).networkOf(client) : null;
    return HostLinkStatus(
      HostLinkPhase.connected,
      completed: HostLinkStep.values.toSet(),
      path: backend.pathOf(client),
      network: network,
    );
  }

  @override
  Future<RemoteNetworkStatus?> inspectNetwork() {
    final client = currentClient;
    final inspector = backend;
    if (_closed || client == null || inspector is! RelayNetworkBackend) return Future.value(null);
    return _networkInspection ??= _inspectNetwork(
      client,
      inspector as RelayNetworkBackend,
    ).whenComplete(() => _networkInspection = null);
  }

  Future<RemoteNetworkStatus?> _inspectNetwork(DshClient client, RelayNetworkBackend inspector) async {
    final epoch = _networkEpoch;
    try {
      final value = await inspector.inspectNetwork(client).timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (_closed || epoch != _networkEpoch || currentClient != client || value == null) return null;
      _emit(_status.withNetwork(value));
      return value;
    } catch (_) {
      return null;
    }
  }

  @override
  void kick() {
    if (_closed) return;
    if (_status.phase == HostLinkPhase.connected) {
      final client = _client;
      if (client != null) unawaited(backend.probe(client).then((_) {}, onError: (_) {}));
    } else if (_status.phase == HostLinkPhase.reconnecting) {
      if (_opening != null) {
        _backoff.reset();
        _delay.skip();
        return;
      }
      final client = _client;
      if (client != null && backend.reconnect(client)) return;
      unawaited(open().then((_) {}, onError: (_) {}));
    } else if (_status.phase == HostLinkPhase.failed && (_status.error?.retryable ?? false)) {
      retry();
    }
  }

  @override
  void retry() {
    if (_status.phase == HostLinkPhase.reconnecting) {
      kick();
      return;
    }
    if (_status.isBusy) return;
    final client = _client;
    if (_status.phase == HostLinkPhase.failed && client != null && backend.reconnect(client)) {
      _emit(const HostLinkStatus(HostLinkPhase.reconnecting, attempt: 1));
      return;
    }
    unawaited(open().then((_) {}, onError: (_) {}));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _delay.cancel();
    await _kickSub?.cancel();
    final client = _client;
    _client = null;
    if (client != null) await client.close().catchError((_) {});
    await _statuses.close();
    await _clients.close();
  }
}


class RelayPairingOffer {
  const RelayPairingOffer({
    required this.server,
    required this.hostName,
    required this.hostPlatform,
    required this.fingerprint,
    required this.token,
  });

  /// Origin of the Server the code belongs to (`https://dsh.r2049.cn`).
  final String server;

  final String hostName;
  final String hostPlatform;

  final String fingerprint;

  final Object token;
}

enum RelayPairingPhase {
  waiting,

  approved,
}

class RelayPairingSession {
  RelayPairingSession({
    required this.code,
    required this.codeExpiresAt,
    required this.phases,
    required this.completed,
    required this._onPause,
    required this._onCancel,
  });

  final String code;
  final DateTime codeExpiresAt;
  final Stream<RelayPairingPhase> phases;

  final Future<RelayHost> completed;
  final void Function(bool paused) _onPause;
  final Future<void> Function() _onCancel;

  set paused(bool value) => _onPause(value);

  Future<void> cancel() => _onCancel();
}

enum RelayPairingErrorKind {
  invalidCode,

  otherServer,

  unsupported,

  expired,

  codeRejected,
  cancelled,

  accountConflict,

  identityMismatch,
  network,
  other,
}

class RelayPairingError implements Exception {
  const RelayPairingError(this.kind, this.message, {this.server, this.detail});

  final RelayPairingErrorKind kind;
  final String message;

  final String? server;

  final String? detail;

  bool get needsNewCode =>
      kind == RelayPairingErrorKind.expired ||
      kind == RelayPairingErrorKind.codeRejected ||
      kind == RelayPairingErrorKind.identityMismatch;

  @override
  String toString() => 'RelayPairingError($kind${detail == null ? '' : ', $detail'})';
}

abstract interface class RelayPairingBackend {
  Future<bool> supportsPairing();

  Future<RelayPairingOffer> resolvePairing(String scanned);

  Future<RelayPairingSession> claimPairing(RelayPairingOffer offer, {String? deepseekUserId});
}
