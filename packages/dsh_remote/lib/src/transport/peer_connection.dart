// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
library;

import 'dart:io';
import 'dart:typed_data';

import '../util/bytes.dart';
import 'transport.dart';

const String remoteDataChannelLabel = 'dsh';

class RemoteIceServer {
  const RemoteIceServer(this.urls, {this.username, this.credential});

  final List<String> urls;
  final String? username;
  final String? credential;

  JsonMap toJson() => {'urls': urls, 'username': ?username, 'credential': ?credential};

  @override
  String toString() => 'RemoteIceServer(${urls.join(' ')})';
}

List<RemoteIceServer> stunOnlyIceServers(List<RemoteIceServer> servers) => [
  for (final server in servers)
    if (server.urls.where(_isStunUrl).toList() case final urls when urls.isNotEmpty) RemoteIceServer(urls),
];

bool _isStunUrl(String url) {
  final value = url.trim().toLowerCase();
  return value.startsWith('stun:') || value.startsWith('stuns:');
}

class RemotePeerHandlers {
  const RemotePeerHandlers({
    required this.onIceCandidate,
    required this.onOpen,
    required this.onMessage,
    required this.onClosed,
    this.iceTransportPolicy = RemoteIceTransportPolicy.all,
  });

  final void Function(JsonMap candidate) onIceCandidate;

  final void Function() onOpen;

  final void Function(Uint8List data) onMessage;

  final void Function(String reason) onClosed;

  final RemoteIceTransportPolicy iceTransportPolicy;
}

enum RemoteIceTransportPolicy { all, relay }

abstract interface class RemotePeerConnection {
  Future<String> createOffer(String channelLabel);

  Future<void> setAnswer(String sdp);

  Future<void> addIceCandidate(JsonMap candidate);

  Future<void> send(Uint8List data);

  Future<List<JsonMap>> stats();

  Future<void> close();
}

typedef RemotePeerConnector =
    Future<RemotePeerConnection> Function(List<RemoteIceServer> iceServers, RemotePeerHandlers handlers);

RemoteTransportMode? selectedPeerPath(List<JsonMap> stats) {
  final pair = _selectedPeerPair(stats);
  if (pair == null) return null;
  final candidates = {
    for (final e in stats)
      if (e['type'] == 'local-candidate' || e['type'] == 'remote-candidate') e['id']: e,
  };
  final local = candidates[pair['localCandidateId']];
  final remote = candidates[pair['remoteCandidateId']];
  if (local == null && remote == null) return null;
  final localType = local?['candidateType'];
  final remoteType = remote?['candidateType'];
  if (localType == 'relay' || remoteType == 'relay') return RemoteTransportMode.turn;
  final lan = _isLanPair(localType, remoteType, _scope(local), _scope(remote));
  return lan ? RemoteTransportMode.lan : RemoteTransportMode.p2p;
}

Duration? selectedPeerRoundTripTime(List<JsonMap> stats) {
  final rtt = _selectedPeerPair(stats)?['currentRoundTripTime'];
  if (rtt is num && rtt.isFinite && rtt >= 0 && rtt <= 3600) {
    return Duration(microseconds: (rtt * Duration.microsecondsPerSecond).round());
  }
  return null;
}

RemotePeerNetworkInfo? selectedPeerNetworkInfo(List<JsonMap> stats) {
  final pair = _selectedPeerPair(stats);
  if (pair == null) return null;
  final candidates = {
    for (final e in stats)
      if (e['type'] == 'local-candidate' || e['type'] == 'remote-candidate') e['id']: e,
  };
  final local = candidates[pair['localCandidateId']];
  final remote = candidates[pair['remoteCandidateId']];
  if (local == null && remote == null) return null;
  final localProtocol = _iceProtocol(local?['protocol']);
  final remoteProtocol = _iceProtocol(remote?['protocol']);
  return RemotePeerNetworkInfo(
    localIpVersion: _ipVersion(local),
    remoteIpVersion: _ipVersion(remote),
    protocol: localProtocol != null && remoteProtocol != null && localProtocol != remoteProtocol
        ? null
        : localProtocol ?? remoteProtocol,
  );
}

JsonMap? _selectedPeerPair(List<JsonMap> stats) {
  final pairs = {
    for (final e in stats)
      if (e['type'] == 'candidate-pair') e['id']: e,
  };
  final ids = {
    for (final e in stats)
      if (e['type'] == 'transport' && e['selectedCandidatePairId'] is String) e['selectedCandidatePairId'],
  };
  if (ids.isNotEmpty) {
    if (ids.length != 1) return null;
    final pair = pairs[ids.single];
    return pair?['state'] == 'failed' ? null : pair;
  }
  final selected = pairs.values.where((e) => e['selected'] == true && e['state'] != 'failed').toList();
  if (selected.isNotEmpty) return selected.length == 1 ? selected.single : null;
  final nominated = pairs.values.where((e) => e['nominated'] == true && e['state'] == 'succeeded').toList();
  return nominated.length == 1 ? nominated.single : null;
}

RemoteIpVersion? _ipVersion(JsonMap? candidate) {
  final address = asString(candidate?['address']) ?? asString(candidate?['ip']);
  if (address == null) return null;
  return switch (InternetAddress.tryParse(address)?.type) {
    InternetAddressType.IPv4 => RemoteIpVersion.ipv4,
    InternetAddressType.IPv6 => RemoteIpVersion.ipv6,
    _ => null,
  };
}

RemoteIceProtocol? _iceProtocol(Object? value) => switch (value) {
  'udp' || 'UDP' => RemoteIceProtocol.udp,
  'tcp' || 'TCP' => RemoteIceProtocol.tcp,
  _ => null,
};

enum _Scope { loopback, linkLocal, private, cgnat, reserved, public, unknown }

_Scope _scope(JsonMap? candidate) {
  final address = asString(candidate?['address']) ?? asString(candidate?['ip']);
  if (address == null || address.isEmpty) return _Scope.unknown;
  if (address.contains(':')) {
    final bytes = InternetAddress.tryParse(address)?.rawAddress;
    if (bytes == null || bytes.length != 16) return _Scope.unknown;
    if (bytes.take(15).every((b) => b == 0) && bytes.last == 1) return _Scope.loopback;
    if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return _Scope.linkLocal;
    if (bytes[0] == 0xfd &&
        bytes[1] == 0x7a &&
        bytes[2] == 0x11 &&
        bytes[3] == 0x5c &&
        bytes[4] == 0xa1 &&
        bytes[5] == 0xe0) {
      return _Scope.cgnat;
    }
    if ((bytes[0] & 0xfe) == 0xfc) return _Scope.private;
    if (bytes[0] == 0xff || bytes.every((b) => b == 0)) return _Scope.reserved;
    return _Scope.public;
  }
  final parts = address.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((p) => p == null || p < 0 || p > 255)) return _Scope.unknown;
  final [a!, b!, _, _] = parts;
  if (a == 0 || a >= 240) return _Scope.reserved;
  if (a == 127) return _Scope.loopback;
  if (a == 169 && b == 254) return _Scope.linkLocal;
  if (a == 100 && b >= 64 && b <= 127) return _Scope.cgnat;
  if (a >= 224) return _Scope.reserved;
  if (a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31)) return _Scope.private;
  return _Scope.public;
}

bool _isLocal(_Scope scope) => scope == _Scope.private || scope == _Scope.linkLocal || scope == _Scope.loopback;

bool _isLanPair(Object? localType, Object? remoteType, _Scope local, _Scope remote) {
  bool explicitlyRemote(_Scope s) => s == _Scope.public || s == _Scope.cgnat || s == _Scope.reserved;
  if (localType == 'host' && remoteType == 'host') return !explicitlyRemote(local) && !explicitlyRemote(remote);
  const direct = {'host', 'prflx'};
  if (!direct.contains(localType) || !direct.contains(remoteType)) return false;
  if (_isLocal(local) && _isLocal(remote)) return true;
  return (localType == 'host' && _isLocal(local) && remoteType == 'prflx' && remote == _Scope.unknown) ||
      (remoteType == 'host' && _isLocal(remote) && localType == 'prflx' && local == _Scope.unknown);
}
