// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
library;

import 'dart:async';
import 'dart:typed_data';

import '../protocol/control.dart';
import '../util/bytes.dart';
import 'peer_connection.dart';
import 'relay_transport.dart';
import 'rtc_chunking.dart';
import 'transport.dart';

class WebRtcUnavailable implements Exception {
  const WebRtcUnavailable(
    this.message, {
    this.timedOut = false,
    this.turnUnavailable = false,
    this.dataChannelOpened = false,
  });
  final String message;
  final bool timedOut;
  final bool turnUnavailable;
  final bool dataChannelOpened;

  @override
  String toString() => 'WebRtcUnavailable: $message';
}

class WebRtcTransport implements LeaseAwareTransport {
  WebRtcTransport._(this._control);

  static Future<WebRtcTransport> negotiate({
    required RelayTransport control,
    required RemotePeerConnector connector,
    required Future<List<RemoteIceServer>> Function(String connectionId) iceServers,
    Duration timeout = const Duration(seconds: 8),
    Duration iceServersTimeout = const Duration(seconds: 10),
    bool relayOnly = false,
  }) async {
    final transport = WebRtcTransport._(control).._relayOnly = relayOnly;
    try {
      await transport._negotiate(connector, iceServers, timeout, iceServersTimeout);
      return transport;
    } on Object catch (error) {
      transport.checkControlHealth();
      await transport._abort(closeControl: error is RemoteTransportException || transport._pendingClose != null);
      if (transport._pendingClose != null) transport._check();
      if (error is RemoteTransportException || error is ProtocolError) rethrow;
      if (error is WebRtcUnavailable) {
        if (!transport._dataChannelOpened) rethrow;
        throw WebRtcUnavailable(error.message, timedOut: error.timedOut, dataChannelOpened: true);
      }
      throw WebRtcUnavailable('WebRTC negotiation failed.', dataChannelOpened: transport._dataChannelOpened);
    }
  }

  final RelayTransport _control;
  RemotePeerConnection? _peer;
  RemoteTransportMode _mode = RemoteTransportMode.p2p;
  RemoteTransportMode? _actualMode;
  Duration? _roundTripTime;
  RemotePeerNetworkInfo? _peerNetwork;
  bool _relayOnly = false;
  bool _answering = false;
  final RtcChunkCodec _outgoing = RtcChunkCodec();
  final RtcChunkCodec _incoming = RtcChunkCodec();
  Completer<void>? _opening;
  bool _dataChannelOpened = false;
  bool _answered = false;
  final List<JsonMap> _remoteCandidates = [];

  List<JsonMap>? _earlyCandidates = [];
  bool _closed = false;
  bool _closedNotified = false;

  TransportDataHandler? _onData;
  TransportHandshakeHandler? _onHandshake;
  TransportClosedHandler? _onClosed;
  final List<void Function()> _backlog = [];
  RemoteTransportClosed? _pendingClose;

  @override
  RemoteTransportMode get mode => _mode;

  RemoteTransportMode? get actualMode => _actualMode;
  Duration? get roundTripTime => _roundTripTime;
  RemotePeerNetworkInfo? get peerNetwork => _peerNetwork;

  Future<void> inspectNetwork() async {
    final peer = _peer;
    if (_closed || peer == null) return;
    try {
      final stats = await peer.stats().timeout(const Duration(milliseconds: 250));
      if (_closed) return;
      _actualMode = selectedPeerPath(stats);
      _roundTripTime = selectedPeerRoundTripTime(stats);
      _peerNetwork = selectedPeerNetworkInfo(stats);
    } on Object {
      _actualMode = null;
      _roundTripTime = null;
      _peerNetwork = null;
    }
  }

  @override
  RemoteConnectionInfo get info => _control.info;

  Future<void> _negotiate(
    RemotePeerConnector connector,
    Future<List<RemoteIceServer>> Function(String connectionId) fetchIceServers,
    Duration localTimeout,
    Duration iceServersTimeout,
  ) async {
    final opening = _opening = Completer<void>();
    opening.future.ignore();
    _control
      ..onSignal = _onSignal
      ..listen(
        onData: (_, _) {},
        onHandshake: (step, data) => _deliver(() => _onHandshake!(step, data)),
        onClosed: _onControlClosed,
      );
    final connectionId = _control.info.connectionId;
    var servers = const <RemoteIceServer>[];
    try {
      servers = await fetchIceServers(connectionId).timeout(iceServersTimeout);
    } on Object catch (_) {}
    _check();
    if (!_relayOnly) servers = stunOnlyIceServers(servers);
    if (_relayOnly &&
        (!_control.directTransports.contains('turn') ||
            !servers.any((s) => s.urls.any((u) => RegExp(r'^turns?:', caseSensitive: false).hasMatch(u.trim()))))) {
      throw const WebRtcUnavailable('No negotiated TURN server is available.', turnUnavailable: true);
    }
    const ceiling = Duration(seconds: 15);
    final serverTimeout = _control.webrtcFallbackTimeout;
    final timeout = serverTimeout == null ? localTimeout : (serverTimeout > ceiling ? ceiling : serverTimeout);
    final RemotePeerConnection peer;
    try {
      final creating = _openPeer(connector, servers, opening);
      peer = await Future.any<RemotePeerConnection>([
        creating,
        opening.future.then((_) => creating),
      ]).timeout(timeout);
    } on TimeoutException {
      _check();
      throw WebRtcUnavailable('No DataChannel within ${timeout.inMilliseconds} ms.', timedOut: true);
    }
    _check();
    final path = await _selectedPath(peer);
    _check();
    _actualMode = path;
    if (!_relayOnly && path == RemoteTransportMode.turn) {
      throw const WebRtcUnavailable('TURN was selected during a direct-only attempt.');
    }
    if (_relayOnly && path != null && path != RemoteTransportMode.turn) {
      throw const WebRtcUnavailable('A non-relay pair was selected during the TURN attempt.');
    }
    final direct = _control.directTransports;
    final selected = path ?? (_relayOnly ? RemoteTransportMode.turn : RemoteTransportMode.p2p);
    final wire = selected == RemoteTransportMode.lan && !direct.contains('lan') ? RemoteTransportMode.p2p : selected;
    if (!direct.contains(wire.name)) throw WebRtcUnavailable('WebRTC selected unnegotiated transport ${wire.name}.');
    _mode = wire;
    _control.sendSignal('transport.selected', {'transport': wire.name});
    _control.confirmWebRtcDataPlane(() => !_closed && _peer != null);
    _opening = null;
  }

  Future<RemotePeerConnection> _openPeer(
    RemotePeerConnector connector,
    List<RemoteIceServer> servers,
    Completer<void> opening,
  ) async {
    final peer = await connector(
      servers,
      RemotePeerHandlers(
        iceTransportPolicy: _relayOnly ? RemoteIceTransportPolicy.relay : RemoteIceTransportPolicy.all,
        onIceCandidate: (candidate) {
          if (_closed) return;
          if (!_relayOnly && _isRelayCandidate(candidate)) return;
          final early = _earlyCandidates;
          if (early != null) {
            early.add(candidate);
          } else {
            _signal('signal.ice', {'candidate': candidate});
          }
        },
        onOpen: () {
          if (_closed) return;
          _dataChannelOpened = true;
          if (!opening.isCompleted) opening.complete();
        },
        onMessage: _receive,
        onClosed: (reason) {
          if (_closed) return;
          if (_opening != null) {
            if (!opening.isCompleted) opening.completeError(WebRtcUnavailable(reason));
            unawaited(_abort());
          } else {
            _fail(RemoteTransportClosed('CONNECTION_FAILED', 'The direct connection closed: $reason'));
          }
        },
      ),
    );
    if (_closed) {
      unawaited(_closePeer(peer));
      _check();
    }
    _peer = peer;
    _check();
    final offer = await peer.createOffer(remoteDataChannelLabel);
    _check();
    _control.sendSignal('signal.offer', {'sdp': _relayOnly ? offer : _withoutRelayCandidates(offer)});
    final early = _earlyCandidates!;
    _earlyCandidates = null;
    for (final candidate in early) {
      _control.sendSignal('signal.ice', {'candidate': candidate});
    }
    await opening.future;
    return peer;
  }

  void _signal(String type, JsonMap payload) {
    if (_closed || _pendingClose != null || _opening == null) return;
    try {
      _control.sendSignal(type, payload);
    } on RemoteTransportException catch (error) {
      _onControlClosed(
        RemoteTransportClosed(error.code, error.message, retryable: error.retryable, closeCode: error.closeCode),
      );
    }
  }

  void _check() {
    checkControlHealth();
    if (_pendingClose case final reason?) {
      throw RemoteTransportException(
        reason.code,
        reason.message,
        retryable: reason.retryable,
        closeCode: reason.closeCode,
      );
    }
    if (_closed) throw const WebRtcUnavailable('The direct connection closed during negotiation.');
  }

  Future<RemoteTransportMode?> _selectedPath(RemotePeerConnection peer) async {
    RemoteTransportMode? path;
    for (var attempt = 0; attempt < 6; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(milliseconds: 50));
      _check();
      try {
        final stats = await peer.stats().timeout(const Duration(milliseconds: 250));
        if (_closed || _pendingClose != null) break;
        path = selectedPeerPath(stats) ?? path;
        _roundTripTime = selectedPeerRoundTripTime(stats);
        _peerNetwork = selectedPeerNetworkInfo(stats);
      } on Object catch (_) {}
      if (path != null && path != RemoteTransportMode.p2p) break;
    }
    return path;
  }

  void _onSignal(ControlFrame frame) {
    final peer = _peer;
    if (_closed || peer == null) return;
    final p = frame.payload;
    switch (frame.type) {
      case 'signal.answer':
        if (_answered || _answering) return;
        _answering = true;
        final answer = p['sdp']! as String;
        unawaited(_applyAnswer(peer, _relayOnly ? answer : _withoutRelayCandidates(answer)));
      case 'signal.ice':
        final candidate = asMap(p['candidate'])!;
        if (!_relayOnly && _isRelayCandidate(candidate)) return;
        if (_answered) {
          unawaited(peer.addIceCandidate(candidate).catchError((Object _) {}));
        } else {
          _remoteCandidates.add(candidate);
        }
      default:
        break;
    }
  }

  static bool _isRelayCandidate(JsonMap candidate) =>
      RegExp(r'(?:^|\s)typ\s+relay(?:\s|$)', caseSensitive: false).hasMatch('${candidate['candidate'] ?? ''}');

  static String _withoutRelayCandidates(String sdp) => sdp
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('a=candidate:') || !_isRelayCandidate({'candidate': line}))
      .join('\n');

  Future<void> _applyAnswer(RemotePeerConnection peer, String sdp) async {
    try {
      await peer.setAnswer(sdp);
    } on Object catch (error) {
      if (_closed) return;
      final opening = _opening;
      if (opening != null && !opening.isCompleted) opening.completeError(WebRtcUnavailable('Invalid answer: $error'));
      return;
    }
    if (_closed) return;
    _answered = true;
    final buffered = [..._remoteCandidates];
    _remoteCandidates.clear();
    for (final candidate in buffered) {
      if (_closed) return;
      await peer.addIceCandidate(candidate).catchError((Object _) {});
    }
  }

  void _onControlClosed(RemoteTransportClosed reason) {
    final opening = _opening;
    if (opening != null) {
      _pendingClose = reason;
      if (!opening.isCompleted) {
        opening.completeError(
          RemoteTransportException(
            reason.code,
            reason.message,
            retryable: reason.retryable,
            closeCode: reason.closeCode,
          ),
        );
      }
      return;
    }
    _fail(reason);
  }

  void _receive(Uint8List frame) {
    if (_closed) return;
    checkControlHealth();
    if (_closed || _pendingClose != null) return;
    final Uint8List? message;
    try {
      message = _incoming.decode(frame);
    } on RtcChunkError catch (error) {
      _fail(RemoteTransportClosed('SECURE_CHANNEL_FAILED', error.message));
      return;
    }
    if (message case final whole?) _deliver(() => _onData!(whole, null));
  }

  void _deliver(void Function() action) {
    if (_onData == null) {
      _backlog.add(action);
    } else {
      action();
    }
  }

  @override
  void listen({
    required TransportDataHandler onData,
    required TransportHandshakeHandler onHandshake,
    required TransportClosedHandler onClosed,
  }) {
    _onData = onData;
    _onHandshake = onHandshake;
    _onClosed = onClosed;
    final backlog = [..._backlog];
    _backlog.clear();
    for (final action in backlog) {
      action();
    }
    final pending = _pendingClose;
    if (pending != null && !_closedNotified) {
      _closedNotified = true;
      onClosed(pending);
    }
  }

  @override
  void markSecureReady() => _control.markSecureReady();

  @override
  void checkControlHealth() => _control.checkControlHealth();

  @override
  Future<void> sendHandshake(int step, Uint8List data) => _control.sendHandshake(step, data);

  @override
  Future<void> send(Uint8List ciphertext, {required int counter}) async {
    final peer = _peer;
    if (peer == null) {
      throw const RemoteTransportException('CONNECTION_FAILED', 'The direct connection is not open.');
    }
    for (final frame in _outgoing.encode(ciphertext)) {
      checkControlHealth();
      if (_closed) throw const RemoteTransportException('CONNECTION_FAILED', 'The direct connection is not open.');
      await peer.send(frame);
    }
  }

  void _fail(RemoteTransportClosed reason) {
    if (_closed) return;
    _closed = true;
    _release();
    if (_onClosed != null) {
      if (!_closedNotified) {
        _closedNotified = true;
        _onClosed!(reason);
      }
    } else {
      _pendingClose = reason;
    }
  }

  void _release({bool closeControl = true}) {
    _control.onSignal = null;
    _incoming.reset();
    _outgoing.reset();
    final peer = _peer;
    _peer = null;
    if (peer != null) unawaited(_closePeer(peer));
    if (closeControl) unawaited(_control.close());
  }

  Future<void> _closePeer(RemotePeerConnection peer) async {
    try {
      await peer.close();
    } on Object catch (_) {}
  }

  Future<void> _abort({bool closeControl = false}) async {
    _closed = true;
    _release(closeControl: closeControl);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _closedNotified = true;
    _release();
  }
}
