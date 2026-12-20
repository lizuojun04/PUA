import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../computer/computer_road.dart';
import '../link_status.dart';
import 'agent_host_link.dart';
import 'agent_host_package.dart';
import 'local_forward.dart';
import 'open_ssh_transport.dart';
import 'ssh_host_config.dart';
import 'ssh_transport.dart';

/// What the person is asked on first contact with a host.
class HostKeyPrompt {
  const HostKeyPrompt({required this.hostName, required this.address, required this.key});

  final String hostName;
  final String address;
  final PresentedHostKey key;
}

/// Shows the "trust this host?" question; true to pin and continue.
typedef HostKeyPrompter = Future<bool> Function(HostKeyPrompt prompt);

/// Persists a newly trusted key for the host.
typedef HostKeyPinner = Future<void> Function(PresentedHostKey key);

typedef PuaClientConnector = Future<DshClient> Function(AgentsAddress address);

/// Trust-on-first-use check against the pinned fingerprint.
enum HostKeyVerdict { trusted, unknown, mismatch }

HostKeyVerdict checkHostKey(SshHostConfig config, PresentedHostKey key) {
  final pinned = config.hostKeyFingerprint;
  if (pinned == null || pinned.isEmpty) return HostKeyVerdict.unknown;
  return pinned == key.fingerprint ? HostKeyVerdict.trusted : HostKeyVerdict.mismatch;
}

HostLinkError hostKeyMismatchError(SshHostConfig config, PresentedHostKey key) => HostLinkError(
  HostLinkErrorKind.hostKeyMismatch,
  appL10n.remoteErrFingerprintChanged,
  detail: appL10n.remoteHostKeyMismatchDetail(config.hostKeyFingerprint.toString(), key.fingerprint, key.shortType),
);

/// The SSH tunnel is disposable. The PUA host and its jobs outlive it.
class SshHostLink implements HostLink {
  SshHostLink({
    required this._config,
    required this._loadSecrets,
    this.localHost,
    this.promptHostKey,
    this.pinHostKey,
    SshTransportFactory? transportFactory,
    this._connectClient,
    Stream<void>? kicks,
    Backoff? backoff,
    this.keepAliveInterval = const Duration(seconds: 15),
    this.keepAliveTimeout = const Duration(seconds: 10),
    this.tunnelProbeTimeout = const Duration(seconds: 10),
    this.retryFirstOpen = true,
  }) : _transportFactory = transportFactory ?? DartSshTransport.connect,
       _backoff = backoff ?? Backoff() {
    _kickSub = kicks?.listen((_) => kick());
  }

  SshHostConfig _config;
  final Future<SshSecrets> Function() _loadSecrets;
  final Future<AgentHostPlace> Function()? localHost;
  final HostKeyPrompter? promptHostKey;
  final HostKeyPinner? pinHostKey;
  final SshTransportFactory _transportFactory;
  final PuaClientConnector? _connectClient;
  final Backoff _backoff;
  final Duration keepAliveInterval;
  final Duration keepAliveTimeout;

  /// Bounds the initial probe and subsequent forwarded channel opens.
  final Duration tunnelProbeTimeout;

  /// False for "测试连接": report the first failure instead of retrying.
  final bool retryFirstOpen;

  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  final _delay = InterruptibleDelay();
  StreamSubscription<void>? _kickSub;
  HostLinkStatus _status = HostLinkStatus.idle;

  SshTransport? _transport;
  SshTransport? _connectingTransport;
  Completer<SshTransport> _ready = Completer<SshTransport>();
  LocalForwarder? _forwarder;
  PuaEndpoint? _endpoint;
  DshClient? _client;
  Future<DshClient>? _opening;
  Timer? _keepAlive;
  int _missedPings = 0;
  bool _closed = false;
  Future<DshClient>? _recovery;
  SshHostConfig get config => _config;
  AgentsAddress? toolsAddress;

  /// Takes a rename, a new working directory or a re-pinned key without
  /// touching the SSH session (a new address or login needs a new link).
  void updateConfig(SshHostConfig next) {
    _config = _config.copyWith(
      name: next.name,
      workingDirectory: () => next.workingDirectory,
      hostKeyType: () => next.hostKeyType,
      hostKeyFingerprint: () => next.hostKeyFingerprint,
    );
  }

  PuaEndpoint? get endpoint => _endpoint;

  /// The live SSH connection, for what else runs on that computer; waits a
  /// while for a reconnect.
  Future<SshTransport> get transport async {
    _checkOpen();
    return _transport ?? await _ready.future.timeout(const Duration(seconds: 20));
  }

  /// The local forward port (null before the first tunnel).
  int? get localPort => _forwarder?.port;

  /// Configured working directory with `~` resolved on the remote.
  String? get resolvedWorkingDirectory => _config.resolvedDirectory(_endpoint?.home);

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
    _teardownTransport();
    _emit(HostLinkStatus(HostLinkPhase.failed, step: _status.step, completed: _status.completed, error: error));
  }

  void _checkOpen() {
    if (_closed) throw StateError('link closed');
  }

  /// One full attempt. Reuses the forwarder and, when the remote endpoint is
  /// unchanged, the existing DshClient.
  Future<DshClient> _connectOnce() async {
    var step = _status.withStep(HostLinkStep.connect);
    void at(HostLinkStep s, {String? detail}) {
      step = step.withStep(s, detail: detail);
      _emit(step);
    }

    at(HostLinkStep.connect, detail: _config.address);
    final secrets = _config.needsStoredSecrets ? await _loadSecrets() : const SshSecrets();
    _checkOpen();
    final transport = _config.auth == SshAuthMethod.openSsh
        ? await OpenSshTransport.connect(_config.host, await localHost!())
        : await _transportFactory(SshConnectParams.of(_config, secrets), (key) async {
            if (_closed) return false;
            at(HostLinkStep.verifyHostKey, detail: '${key.shortType} ${key.fingerprint}');
            switch (checkHostKey(_config, key)) {
              case HostKeyVerdict.trusted:
                return true;
              case HostKeyVerdict.mismatch:
                throw hostKeyMismatchError(_config, key);
              case HostKeyVerdict.unknown:
                final prompt = promptHostKey;
                if (prompt == null) {
                  throw HostLinkError(
                    HostLinkErrorKind.hostKeyUnverified,
                    appL10n.remoteErrFingerprintUnconfirmed,
                    detail: '${key.shortType} ${key.fingerprint}',
                  );
                }
                final ok = await prompt(HostKeyPrompt(hostName: _config.name, address: _config.address, key: key));
                if (_closed) return false;
                if (!ok) {
                  throw HostLinkError(HostLinkErrorKind.hostKeyRejected, appL10n.remoteHostTrustCancelled);
                }
                _config = _config.copyWith(hostKeyType: () => key.type, hostKeyFingerprint: () => key.fingerprint);
                await pinHostKey?.call(key);
                if (_closed) return false;
                return true;
            }
          });
    if (_closed) {
      transport.close();
      throw StateError('link closed');
    }
    // Own the authenticated connection while bootstrap/probe are pending.
    _connectingTransport = transport;
    at(HostLinkStep.startHost, detail: appL10n.puaStarting);
    try {
      final host = AgentHostLink(() async => transport);
      final running = await host.runningPua();
      _checkOpen();
      DshClient? client;
      if (running != null) {
        try {
          client = await _attach(transport, running, at);
        } on HostLinkError catch (error) {
          // A crash can leave host.json behind. Never replace a live host
          // after a login failure or a timeout opening a channel.
          if (error.diagnosticCode != HostLinkDiagnosticCode.sshTunnelRefused &&
              !(transport is OpenSshTransport &&
                  error.kind == HostLinkErrorKind.tunnelFailed &&
                  error.diagnosticCode == null)) {
            rethrow;
          }
          _checkOpen();
        }
      }
      if (client == null) {
        final package = await AgentHostPackage.load(rootBundle, id: AppInfo.version);
        _checkOpen();
        final started = await host.startPua(package);
        _checkOpen();
        client = await _attach(transport, started, at);
      }
      _checkOpen();
      _connectingTransport = null;
      _installTransport(transport);
      _emit(
        HostLinkStatus(HostLinkPhase.connected, completed: HostLinkStep.values.toSet(), detail: appL10n.puaConnected),
      );
      _startKeepAlive();
      return client;
    } on AgentHostException catch (e) {
      transport.close();
      throw HostLinkError(HostLinkErrorKind.hostStartFailed, switch (e.kind) {
        AgentHostFailure.noNode || AgentHostFailure.oldNode => appL10n.puaNeedsNode,
        AgentHostFailure.noShell => appL10n.remoteErrNoShell,
        AgentHostFailure.failed => appL10n.puaStartFailed,
      }, detail: e.detail);
    } catch (e) {
      transport.close();
      if (identical(_transport, transport)) _teardownTransport();
      rethrow;
    } finally {
      if (identical(_connectingTransport, transport)) _connectingTransport = null;
    }
  }

  Future<DshClient> _attach(
    SshTransport transport,
    PuaEndpoint endpoint,
    void Function(HostLinkStep, {String? detail}) at,
  ) async {
    at(HostLinkStep.tunnel, detail: '127.0.0.1:${endpoint.port}');
    // OpenSSH -W returns a pipe before the channel is accepted. The host ping
    // below is the first operation that can detect refusal on that transport.
    if (transport is! OpenSshTransport) {
      try {
        await transport
            .openTunnel('127.0.0.1', endpoint.port)
            .then((channel) => channel.destroy())
            .timeout(tunnelProbeTimeout);
      } catch (e) {
        throw HostLinkError(
          HostLinkErrorKind.tunnelFailed,
          appL10n.puaTunnelFailed,
          detail: '$e',
          retryable: true,
          diagnosticCode: e is TimeoutException
              ? HostLinkDiagnosticCode.sshTunnelTimedOut
              : e is TunnelRefused
              ? HostLinkDiagnosticCode.sshTunnelRefused
              : HostLinkDiagnosticCode.sshTunnelFailed,
        );
      }
      _checkOpen();
    }
    if (_forwarder == null) {
      final forwarder = await LocalForwarder.bind(_openChannel);
      if (_closed) {
        await forwarder.close();
        throw StateError('link closed');
      }
      _forwarder = forwarder;
    }
    at(HostLinkStep.login);
    final previous = _endpoint;
    final existing = _client;
    final reuse = existing != null && previous?.port == endpoint.port && previous?.token == endpoint.token;
    final address = AgentsAddress(
      uri: Uri(scheme: 'http', host: '127.0.0.1', port: _forwarder!.port),
      token: endpoint.token,
    );
    _endpoint = endpoint;
    DshClient? client;
    try {
      final connect = _connectClient;
      if (connect != null) {
        client = reuse ? existing : await connect(address);
      } else {
        client = reuse ? existing : DshClient(address.connect());
        toolsAddress = await client.connection.agentHostPing() ? address : null;
      }
      _checkOpen();
    } catch (e) {
      _endpoint = previous;
      if (!reuse && client != null) await client.close().catchError((_) {});
      if (e is DshHttpException) {
        throw HostLinkError(
          HostLinkErrorKind.loginFailed,
          appL10n.puaLoginFailed,
          detail: '$e',
          retryable: e.statusCode >= 500,
        );
      }
      if (e is DshTransportException) {
        throw HostLinkError(HostLinkErrorKind.tunnelFailed, appL10n.puaTunnelFailed, detail: '$e', retryable: true);
      }
      rethrow;
    }
    _client = client;
    if (!reuse && existing != null) {
      _clients.add(client);
      unawaited(existing.close().catchError((_) {}));
    }
    return client;
  }

  void _installTransport(SshTransport transport) {
    _transport = transport;
    if (!_ready.isCompleted) _ready.complete(transport);
    unawaited(
      transport.done.then((_) {
        if (identical(_transport, transport)) {
          _lost(
            HostLinkError(
              HostLinkErrorKind.unreachable,
              appL10n.remoteErrSshDisconnected,
              retryable: true,
              diagnosticCode: HostLinkDiagnosticCode.sshTransportEnded,
            ),
          );
        }
      }),
    );
  }

  void _teardownTransport() {
    _keepAlive?.cancel();
    _keepAlive = null;
    final transport = _transport;
    _transport = null;
    if (_ready.isCompleted) _ready = Completer<SshTransport>();
    transport?.close();
    _forwarder?.dropConnections();
  }

  /// Channels for the forwarder: waits (bounded) for a live SSH connection.
  Future<TunnelChannel> _openChannel() async {
    _checkOpen();
    final transport = _transport ?? _connectingTransport ?? await _ready.future.timeout(const Duration(seconds: 20));
    _checkOpen();
    final port = _endpoint?.port;
    if (port == null) throw StateError('no remote endpoint yet');
    var abandoned = false;
    try {
      return await transport
          .openTunnel('127.0.0.1', port)
          .then((channel) {
            if (abandoned ||
                _closed ||
                (!identical(transport, _transport) && !identical(transport, _connectingTransport))) {
              channel.destroy();
              throw StateError('SSH channel no longer active');
            }
            return channel;
          })
          .timeout(tunnelProbeTimeout);
    } catch (_) {
      // A timeout does not cancel the SSH request: dispose a late success.
      abandoned = true;
      rethrow;
    }
  }

  void _startKeepAlive() {
    _keepAlive?.cancel();
    _missedPings = 0;
    _keepAlive = Timer.periodic(keepAliveInterval, (_) => unawaited(_keepAliveTick()));
  }

  Future<void> _keepAliveTick() async {
    if (!await _ping(keepAliveTimeout)) return;
    await _probeHost();
  }

  Future<void> _probeHost() async {
    final client = _client;
    try {
      await client?.connection.agentHostPing(timeout: keepAliveTimeout);
    } on DshException catch (e) {
      if (identical(client, _client)) {
        _lost(HostLinkError(HostLinkErrorKind.tunnelFailed, appL10n.puaTunnelFailed, detail: '$e', retryable: true));
      }
    }
  }

  Future<bool> _ping(Duration timeout) async {
    final transport = _transport;
    if (transport == null || _closed) return false;
    try {
      await transport.ping(timeout: timeout);
      _missedPings = 0;
      return true;
    } catch (_) {
      _missedPings++;
      if (_missedPings >= 2 && identical(transport, _transport)) {
        _lost(
          HostLinkError(
            HostLinkErrorKind.unreachable,
            appL10n.remoteErrSshUnresponsive,
            retryable: true,
            diagnosticCode: HostLinkDiagnosticCode.sshKeepaliveMissed,
          ),
        );
      }
      return false;
    }
  }

  void _lost(HostLinkError reason) {
    if (_closed || _recovery != null || _status.phase == HostLinkPhase.failed) return;
    if (_status.phase != HostLinkPhase.connected) return;
    _teardownTransport();
    unawaited(_recover(reason).then((_) {}, onError: (_) {}));
  }

  /// Reconnect loop with backoff. Resolves with the (possibly new) client.
  Future<DshClient> _recover(HostLinkError reason) {
    final pending = _recovery;
    if (pending != null) return pending;
    // Status listeners can call open() as soon as the retry loop emits.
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
            diagnosticCode: last.diagnosticCode,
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

  /// Kills the current SSH connection as if the network dropped (live tests).
  void debugDropTransport() => _transport?.close();

  @override
  void kick() {
    if (_closed) return;
    switch (_status.phase) {
      case HostLinkPhase.connected:
        // Network changed under us: a quick ping tells whether the socket
        // survived; a dead one triggers reconnect without waiting for the
        // regular keepalive.
        unawaited(() async {
          final alive = await _ping(const Duration(seconds: 5));
          if (!alive) {
            _backoff.reset();
            _lost(
              HostLinkError(
                HostLinkErrorKind.unreachable,
                appL10n.remoteErrSshNetworkChanged,
                retryable: true,
                diagnosticCode: HostLinkDiagnosticCode.sshKickProbeFailed,
              ),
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
    if (_status.phase == HostLinkPhase.connected) unawaited(_probeHost());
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
    final connecting = _connectingTransport;
    _connectingTransport = null;
    connecting?.close();
    await _kickSub?.cancel();
    _teardownTransport();
    await _forwarder?.close();
    _forwarder = null;
    final client = _client;
    _client = null;
    if (client != null) await client.close().catchError((_) {});
    await _statuses.close();
    await _clients.close();
  }
}

/// Connects just far enough to read the server's host key, without logging
/// in: used to ask "trust this host?" before a host becomes active.
Future<PresentedHostKey> fetchHostKey(SshHostConfig config, {SshTransportFactory? transportFactory}) async {
  PresentedHostKey? seen;
  // A dummy password: verification happens before authentication, and the
  // verifier refuses, so nothing is ever sent.
  final params = SshConnectParams(
    host: config.host.trim(),
    port: config.port,
    username: config.user.trim(),
    auth: SshAuthMethod.password,
    secrets: const SshSecrets(password: 'x'),
  );
  try {
    final transport = await (transportFactory ?? DartSshTransport.connect)(params, (key) {
      seen = key;
      return false;
    });
    transport.close();
  } catch (e) {
    if (seen != null) return seen!;
    if (e is HostLinkError) rethrow;
    throw HostLinkError(HostLinkErrorKind.unreachable, appL10n.remoteErrReadFingerprint, detail: '$e', retryable: true);
  }
  if (seen != null) return seen!;
  throw HostLinkError(HostLinkErrorKind.other, appL10n.remoteErrNoFingerprint);
}
