library;

class RemoteFailure {
  const RemoteFailure(this.code, this.message, {required this.retryable});

  final String code;

  final String message;
  final bool retryable;

  @override
  String toString() => 'RemoteFailure($code${retryable ? '' : ', terminal'}): $message';
}

class RemoteConnectException implements Exception {
  const RemoteConnectException(this.failure);

  final RemoteFailure failure;

  String get code => failure.code;

  @override
  String toString() => 'RemoteConnectException(${failure.code}): ${failure.message}';
}

enum RemoteConnectionPhase {
  connecting,

  connected,

  reconnecting,

  failed,

  closed,
}

class RemoteConnectionState {
  const RemoteConnectionState(this.phase, {required this.hostId, this.failure, this.transport, this.at});

  final RemoteConnectionPhase phase;
  final String hostId;

  final RemoteFailure? failure;

  final String? transport;
  final DateTime? at;

  bool get isConnected => phase == RemoteConnectionPhase.connected;

  @override
  String toString() =>
      'RemoteConnectionState(${phase.name}${transport == null ? '' : ' via $transport'}${failure == null ? '' : ', $failure'})';
}
