library;

import 'dart:typed_data';


enum RemoteTransportMode { lan, p2p, turn, relay }

enum RemoteGatewayLane { primary, other }

enum RemoteIpVersion { ipv4, ipv6 }

enum RemoteIceProtocol { udp, tcp }

class RemotePeerNetworkInfo {
  const RemotePeerNetworkInfo({this.localIpVersion, this.remoteIpVersion, this.protocol});

  final RemoteIpVersion? localIpVersion;
  final RemoteIpVersion? remoteIpVersion;
  final RemoteIceProtocol? protocol;
}

enum RemoteNetworkFallbackReason {
  webrtcUnavailable,
  directFailed,
  directTimeout,
  directRecentlyFailed,
  turnUnavailable,
  turnFailed,
  turnTimeout,
  pathUnverified,
}

class RemoteNetworkDiagnostics {
  const RemoteNetworkDiagnostics({
    required this.transportMode,
    required this.observedAt,
    this.gatewayLane,
    this.connectionDuration,
    this.roundTripTime,
    this.fallbackReason,
    this.peerNetwork,
  });

  final RemoteTransportMode? transportMode;
  final RemoteGatewayLane? gatewayLane;
  final Duration? connectionDuration;
  final Duration? roundTripTime;
  final RemoteNetworkFallbackReason? fallbackReason;
  final RemotePeerNetworkInfo? peerNetwork;
  final DateTime observedAt;
}

class RemoteConnectionInfo {
  const RemoteConnectionInfo({required this.connectionId, required this.localDeviceId, required this.remoteDeviceId});

  final String connectionId;
  final String localDeviceId;
  final String remoteDeviceId;
}

class RemoteTransportClosed {
  const RemoteTransportClosed(this.code, this.message, {this.retryable = true, this.closeCode});

  final String code;
  final String message;
  final bool retryable;

  final int? closeCode;

  @override
  String toString() => 'RemoteTransportClosed($code${closeCode == null ? '' : ' ws=$closeCode'}): $message';
}

typedef TransportDataHandler = void Function(Uint8List ciphertext, int? counter);
typedef TransportHandshakeHandler = void Function(int step, Uint8List data);
typedef TransportClosedHandler = void Function(RemoteTransportClosed reason);

abstract class SecureHandshakeTransport {
  RemoteTransportMode get mode;

  RemoteConnectionInfo get info;

  void listen({
    required TransportDataHandler onData,
    required TransportHandshakeHandler onHandshake,
    required TransportClosedHandler onClosed,
  });

  Future<void> sendHandshake(int step, Uint8List data);

  Future<void> send(Uint8List ciphertext, {required int counter});

  Future<void> close();
}

abstract interface class LeaseAwareTransport implements SecureHandshakeTransport {
  void markSecureReady();

  void checkControlHealth();
}

class RemoteTransportException implements Exception {
  const RemoteTransportException(this.code, this.message, {this.retryable = true, this.closeCode});

  final String code;
  final String message;
  final bool retryable;
  final int? closeCode;

  @override
  String toString() => 'RemoteTransportException($code): $message';
}
