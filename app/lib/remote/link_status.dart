import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';

import '../l10n/l10n.dart';

enum HostLinkPhase {
  idle,

  connecting,

  connected,

  reconnecting,

  failed,
}

enum HostLinkStep {
  connect,
  verifyHostKey,
  startHost,
  tunnel,
  login;

  String get label => switch (this) {
    HostLinkStep.connect => appL10n.remoteStepConnect,
    HostLinkStep.verifyHostKey => appL10n.remoteStepVerifyHostKey,
    HostLinkStep.startHost => appL10n.remoteStepStartHost,
    HostLinkStep.tunnel => appL10n.remoteStepTunnel,
    HostLinkStep.login => appL10n.commonSignIn,
  };
}

class HostLinkError implements Exception {
  const HostLinkError(this.kind, this.message, {this.detail, this.retryable = false, this.diagnosticCode});

  final HostLinkErrorKind kind;

  final String message;

  final String? detail;

  final bool retryable;

  final HostLinkDiagnosticCode? diagnosticCode;

  @override
  String toString() => detail == null ? message : appL10n.remoteErrorDetail(message, detail!);
}

enum RelayPath {
  lan,
  p2p,
  direct,
  turn,
  relay;

  String get label => switch (this) {
    RelayPath.lan => appL10n.remotePathLan,
    RelayPath.p2p => appL10n.remotePathP2p,
    RelayPath.direct => appL10n.remotePathDirect,
    RelayPath.turn => appL10n.remotePathTurn,
    RelayPath.relay => appL10n.remotePathRelay,
  };
}

enum HostLinkErrorKind {
  unreachable,
  authFailed,
  badPrivateKey,
  hostKeyMismatch,
  hostKeyRejected,
  hostKeyUnverified,
  noShell,
  hostStartFailed,
  hostTimeout,
  tunnelFailed,
  loginFailed,
  notLoggedIn,
  hostOffline,
  unavailable,
  other,
}

enum HostLinkDiagnosticCode {
  unknown,
  sshTransportEnded,
  sshKeepaliveMissed,
  sshKickProbeFailed,
  sshTunnelTimedOut,
  sshTunnelRefused,
  sshTunnelFailed,
  remoteHostOffline,
  remoteAccountAuthRequired,
  remoteDeviceRevoked,
  remoteTokenExpired,
  remotePeerIdentityMismatch,
  remoteHostNotTrusted,
  remoteConnectionReplaced,
  remoteConnectionRejected,
  remoteMembershipRequired,
  remoteDeviceNotFound,
  remoteHarnessVersionIncompatible,
  remoteProtocolMismatch,
  remoteUnsupportedVersion,
  remoteCapabilityNotSupported,
  remoteFrameTooLarge,
  remoteInvalidMessage,
  remoteSecureChannelFailed,
  remoteRpcTimeout,
  remoteConnectionFailed,
  remoteRateLimited,
  remoteHistoryModeChanged,
}

enum NetworkIpVersion { ipv4, ipv6 }

enum NetworkIceProtocol { udp, tcp }

class RemoteNetworkStatus {
  const RemoteNetworkStatus({
    this.path,
    this.connectDuration,
    this.roundTripTime,
    this.fallbackReason,
    this.observedAt,
    this.localIpVersion,
    this.remoteIpVersion,
    this.iceProtocol,
  });
  final RelayPath? path;
  final Duration? connectDuration;
  final Duration? roundTripTime;
  final NetworkIpVersion? localIpVersion;
  final NetworkIpVersion? remoteIpVersion;
  final NetworkIceProtocol? iceProtocol;

  final String? fallbackReason;
  final DateTime? observedAt;

  String? get safeFallbackReason => fallbackReason == null
      ? null
      : const {
          'webrtcUnavailable',
          'directFailed',
          'directTimeout',
          'directRecentlyFailed',
          'turnUnavailable',
          'turnFailed',
          'turnTimeout',
          'pathUnverified',
        }.contains(fallbackReason)
      ? fallbackReason
      : 'unknown';
}

abstract interface class NetworkInspectableHostLink {
  Future<RemoteNetworkStatus?> inspectNetwork();
}

class HostLinkStatus {
  const HostLinkStatus(
    this.phase, {
    this.step,
    this.completed = const {},
    this.error,
    this.attempt = 0,
    this.nextRetryAt,
    this.detail,
    this.path,
    this.network,
  });

  static const idle = HostLinkStatus(HostLinkPhase.idle);

  final HostLinkPhase phase;

  final HostLinkStep? step;

  final Set<HostLinkStep> completed;

  final HostLinkError? error;

  final int attempt;
  final DateTime? nextRetryAt;

  final String? detail;

  final RelayPath? path;
  final RemoteNetworkStatus? network;

  HostLinkStatus withNetwork(RemoteNetworkStatus value) => HostLinkStatus(
    phase,
    step: step,
    completed: completed,
    error: error,
    attempt: attempt,
    nextRetryAt: nextRetryAt,
    detail: detail,
    path: value.path,
    network: value,
  );

  bool get isConnected => phase == HostLinkPhase.connected;
  bool get isBusy => phase == HostLinkPhase.connecting || phase == HostLinkPhase.reconnecting;

  HostLinkStatus withStep(HostLinkStep next, {String? detail}) => HostLinkStatus(
    phase == HostLinkPhase.reconnecting ? HostLinkPhase.reconnecting : HostLinkPhase.connecting,
    step: next,
    completed: {
      for (final s in HostLinkStep.values)
        if (s.index < next.index) s,
    },
    attempt: attempt,
    detail: detail,
  );

  String get summary => switch (phase) {
    HostLinkPhase.idle => appL10n.commonNotConnected,
    HostLinkPhase.connecting => step == null ? appL10n.remoteConnecting : '${step!.label}…',
    HostLinkPhase.connected => appL10n.remoteConnected,
    HostLinkPhase.reconnecting => attempt <= 1 ? appL10n.remoteReconnecting : appL10n.remoteReconnectAttempt(attempt),
    HostLinkPhase.failed => appL10n.commonConnectionFailed,
  };

  @override
  String toString() => 'HostLinkStatus($phase, step: $step, attempt: $attempt, error: $error)';
}

abstract class HostLink {
  HostLinkStatus get status;
  Stream<HostLinkStatus> get statuses;

  DshClient? get currentClient;

  Stream<DshClient> get clients;

  Future<DshClient> open();

  void kick();

  void retry();

  Future<void> close();
}

class Backoff {
  Backoff({
    this.initial = const Duration(seconds: 1),
    this.max = const Duration(seconds: 30),
    this.maxAttempts = 8,
    math.Random? random,
  }) : _random = random ?? math.Random();

  final Duration initial;
  final Duration max;

  final int? maxAttempts;
  final math.Random _random;
  int attempt = 0;

  bool get exhausted => maxAttempts != null && attempt >= maxAttempts!;

  Duration next() {
    attempt++;
    final exp = initial.inMilliseconds * math.pow(2, attempt - 1);
    final capped = math.min(exp.toDouble(), max.inMilliseconds.toDouble());
    final ms = capped / 2 + _random.nextDouble() * capped / 2;
    return Duration(milliseconds: ms.round());
  }

  void reset() => attempt = 0;
}

class InterruptibleDelay {
  Timer? _timer;
  Completer<void>? _completer;

  Future<void> wait(Duration duration) {
    cancel();
    final completer = _completer = Completer<void>();
    _timer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  void skip() {
    _timer?.cancel();
    final completer = _completer;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  void cancel() => skip();

  bool get waiting => _completer != null && !_completer!.isCompleted;
}
