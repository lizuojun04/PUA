import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException;

import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'computer_road.dart';

/// A local or paired computer connects through its agent host.
class ComputerLink implements HostLink {
  ComputerLink({
    required ComputerRoad road,
    this.name = '',
    Stream<void>? kicks,
    Backoff? backoff,
    this.probeEvery = const Duration(seconds: 15),
    this.retryFirstOpen = true,
  }) : _road = road,
       _backoff = backoff ?? Backoff() {
    road.onBroken = (reason) => _lost(_roadError(reason));
    _kickSub = kicks?.listen((_) => kick());
  }

  final ComputerRoad _road;
  final Backoff _backoff;
  final Duration probeEvery;

  /// False for "test the connection": report the first failure instead of retrying.
  final bool retryFirstOpen;

  /// The computer's own name, for messages.
  final String name;

  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();
  StreamSubscription<void>? _kickSub;
  HostLinkStatus _status = HostLinkStatus.idle;

  AgentsAddress? toolsAddress;
  DshConnection? _agents;
  DshClient? _client;
  AgentsAddress? _clientAddress;
  Future<DshClient>? _opening, _recovery;
  Timer? _probe;
  int _missed = 0;
  bool _closed = false;

  /// Where the agents of that computer are, while connected.
  DshConnection? get agents => _status.isConnected ? _agents : null;

  /// For [DshClient.agentHost].
  Future<DshConnection?> agentHost() async =>
      agents ?? (throw const DshTransportException('the computer is not connected'));

  @override
  HostLinkStatus get status => _status;

  @override
  DshClient? get currentClient => _status.isConnected ? _client : null;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  void _emit(HostLinkStatus next) {
    if (_closed && next.phase != HostLinkPhase.idle) return;
    _status = next;
    _statuses.add(next);
  }

  void _checkOpen() {
    if (_closed) throw StateError('link closed');
  }

  @override
  Future<DshClient> open() {
    if (_closed) return Future.error(StateError('link closed'));
    final client = _client;
    if (client != null && _status.isConnected) return Future.value(client);
    final recovery = _recovery;
    if (recovery != null) return recovery;
    return _opening ??= _openFirst().whenComplete(() => _opening = null);
  }

  Future<DshClient> _openFirst() async {
    _backoff.reset();
    _emit(const HostLinkStatus(HostLinkPhase.connecting, step: HostLinkStep.connect));
    try {
      return await _connectOnce();
    } on HostLinkError catch (e) {
      if (!e.retryable || !retryFirstOpen) {
        _fail(e);
        rethrow;
      }
      return _recover(e);
    } catch (e) {
      final error = HostLinkError(
        HostLinkErrorKind.other,
        appL10n.commonConnectionFailed,
        detail: '$e',
        retryable: true,
      );
      if (!retryFirstOpen) {
        _fail(error);
        throw error;
      }
      return _recover(error);
    }
  }

  void _fail(HostLinkError error) {
    _teardown();
    _emit(HostLinkStatus(HostLinkPhase.failed, step: _status.step, completed: _status.completed, error: error));
  }

  String get _label => name.isEmpty ? appL10n.commonRemoteHost : name;

  HostLinkError _roadError(GatewayException error) => switch (error.code) {
    'unknown' => HostLinkError(HostLinkErrorKind.authFailed, appL10n.computerErrUnknown(_label)),
    'version' => HostLinkError(HostLinkErrorKind.other, appL10n.computerErrVersion(_label)),
    _ => HostLinkError(
      HostLinkErrorKind.unreachable,
      appL10n.computerErrUnreachable(_label),
      detail: error.toString(),
      retryable: true,
    ),
  };

  Future<DshClient> _connectOnce() async {
    var step = _status.withStep(HostLinkStep.connect);
    void at(HostLinkStep s, {String? detail}) {
      step = step.withStep(s, detail: detail);
      _emit(step);
    }

    at(HostLinkStep.connect);
    final AgentsAddress address;
    try {
      address = await _road.connectAgents();
    } on GatewayException catch (e) {
      throw _roadError(e);
    }
    _checkOpen();
    final agents = address.connect();
    try {
      at(HostLinkStep.startHost, detail: appL10n.puaStarting);
      try {
        final managed = await agents.agentHostPing();
        toolsAddress = managed ? address : null;
      } on DshException catch (e) {
        throw HostLinkError(
          HostLinkErrorKind.unreachable,
          appL10n.computerErrUnreachable(_label),
          detail: '$e',
          retryable: true,
        );
      }
      _checkOpen();
      final client = _useAgents(address);
      _swapAgents(agents);
      _emit(HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet()));
      _startProbe();
      return client;
    } catch (e) {
      if (!identical(_agents, agents)) agents.close();
      rethrow;
    }
  }

  void _swapAgents(DshConnection next) {
    final old = _agents;
    _agents = next;
    if (old != null && !identical(old, next)) old.close();
  }

  DshClient _useAgents(AgentsAddress address) {
    final old = _client;
    if (old != null && _clientAddress?.uri == address.uri && _clientAddress?.token == address.token) return old;
    final client = DshClient(address.connect())..agentHost = agentHost;
    _client = client;
    _clientAddress = address;
    if (old != null) {
      _clients.add(client);
      unawaited(old.close().catchError((_) {}));
    }
    return client;
  }

  void _startProbe() {
    _probe?.cancel();
    _missed = 0;
    _probe = Timer.periodic(probeEvery, (_) => unawaited(_probeTick()));
  }

  Future<bool> _ping(Duration timeout) async {
    final agents = _agents;
    if (agents == null || _closed) return false;
    try {
      await agents.agentHostPing(timeout: timeout);
      _missed = 0;
      return true;
    } catch (_) {
      _missed++;
      if (_missed >= 2 && identical(agents, _agents)) {
        _lost(HostLinkError(HostLinkErrorKind.unreachable, appL10n.computerErrUnreachable(_label), retryable: true));
      }
      return false;
    }
  }

  Future<void> _probeTick() async {
    await _ping(const Duration(seconds: 8));
  }

  void _teardown() {
    _probe?.cancel();
    _probe = null;
    _road.dropConnections();
  }

  void _lost(HostLinkError reason) {
    if (_closed || _recovery != null || _status.phase != HostLinkPhase.connected) return;
    _teardown();
    unawaited(_recover(reason).then((_) {}, onError: (_) {}));
  }

  /// Reconnect loop with backoff. Resolves with the (possibly new) client.
  Future<DshClient> _recover(HostLinkError reason) {
    final pending = _recovery;
    if (pending != null) return pending;
    final result = Completer<DshClient>();
    _recovery = result.future;
    result.complete(_runRecovery(reason));
    return result.future;
  }

  Future<DshClient> _runRecovery(HostLinkError reason) async {
    var last = reason;
    try {
      while (!_closed) {
        if (_backoff.exhausted) {
          final error = HostLinkError(
            last.kind,
            last.message,
            detail: [if (last.detail != null) last.detail!, appL10n.remoteRetryCount(_backoff.attempt)].join('\n'),
            retryable: true,
          );
          _fail(error);
          throw error;
        }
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
        if (_closed) break;
        try {
          final client = await _connectOnce();
          _backoff.reset();
          return client;
        } on HostLinkError catch (e) {
          if (_closed) break;
          if (!e.retryable) {
            _fail(e);
            rethrow;
          }
          last = e;
        } catch (e) {
          if (_closed) break;
          last = HostLinkError(HostLinkErrorKind.other, appL10n.commonConnectionFailed, detail: '$e', retryable: true);
        }
      }
      throw StateError('link closed');
    } finally {
      _recovery = null;
    }
  }

  @override
  void kick() {
    if (_closed) return;
    switch (_status.phase) {
      case HostLinkPhase.connected:
        // The network may have changed under the gateway: a quick question tells whether it survived.
        unawaited(() async {
          if (!await _ping(const Duration(seconds: 5))) {
            _backoff.reset();
            _lost(
              HostLinkError(HostLinkErrorKind.unreachable, appL10n.computerErrUnreachable(_label), retryable: true),
            );
          }
        }());
      case HostLinkPhase.reconnecting:
        _backoff.reset();
        _delay.skip();
      case HostLinkPhase.failed:
        if (_status.error?.retryable ?? false) retry();
      case HostLinkPhase.idle || HostLinkPhase.connecting:
        break;
    }
  }

  @override
  void retry() {
    if (_closed || _status.isBusy && _status.phase != HostLinkPhase.reconnecting) return;
    if (_status.phase == HostLinkPhase.reconnecting) {
      _backoff.reset();
      _delay.skip();
      return;
    }
    if (_status.phase == HostLinkPhase.failed || _status.phase == HostLinkPhase.idle) {
      unawaited(open().then((_) {}, onError: (_) {}));
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _emit(HostLinkStatus.idle);
    _closed = true;
    _delay.cancel();
    _probe?.cancel();
    await _kickSub?.cancel();
    await _road.close();
    _agents?.close();
    _agents = null;
    final client = _client;
    _client = null;
    if (client != null) await client.close().catchError((_) {});
    await _statuses.close();
    await _clients.close();
  }
}
