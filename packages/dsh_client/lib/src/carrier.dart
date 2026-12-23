library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'binary_response.dart';
import 'connection.dart';
import 'errors.dart';
import 'host_http.dart';
import 'json.dart';
import 'mux.dart';
import 'rpc.dart';
import 'rpc_envelope.dart';

abstract class DshCarrier {
  String get kind;

  String? get hostVersion => null;

  DshTracer? get tracer;

  bool get supportsUplink => true;

  bool allowsEndpoint(String endpoint) => true;

  Set<String>? get peerCapabilities => null;

  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout});

  Future<DshMuxLink> openLink(MuxOptions options);

  Future<void> close();
}

typedef DshMuxFrameHandler = void Function(Map<String, Object?> frame);

typedef DshMuxLossHandler = void Function(DshCarrierLostException failure, Object? cause);

abstract class DshMuxLink {
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost});

  void open(String streamId, String endpoint, Map<String, Object?> payload);

  void sendItem(String streamId, Object? value);

  void endUplink(String streamId);

  void cancel(String streamId);

  Future<void> close(int code, String reason);
}

class DshHttpCarrier extends DshCarrier {
  DshHttpCarrier(this.connection);

  final DshConnection connection;

  @override
  String get kind => 'http';

  @override
  DshTracer? get tracer => connection.tracer;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    final rpcId = uuidV4();
    final envelope = <String, Object?>{
      'type': 'client-request',
      'rpcId': rpcId,
      'method': endpoint,
      'payload': {'args': args},
    };
    tracer?.call(DshTraceEntry('out', 'rpc', envelope));
    final response = await connection.postJson('/api/$endpoint', envelope, timeout: timeout);
    if (response.statusCode != 200) {
      tracer?.call(
        DshTraceEntry('in', 'rpc', {'endpoint': endpoint, 'status': response.statusCode, 'body': response.text}),
      );
      throw DshHttpException(
        response.statusCode,
        httpRpcStatusMessage(response.statusCode, endpoint),
        body: response.text,
      );
    }
    final Map<String, Object?>? decoded;
    if (response.contentType == 'multipart/form-data') {
      final boundary = response.contentTypeParameters.entries
          .where((e) => e.key.toLowerCase() == 'boundary')
          .map((e) => e.value)
          .firstOrNull;
      if (boundary == null || boundary.isEmpty) {
        throw DshProtocolException('$endpoint: multipart result without a boundary');
      }
      decoded = decodeBinaryResponse(response.body, boundary);
    } else {
      final json = _decodeJsonBody(response.body);
      decoded = asMap(json is Future<Object?> ? await json : json);
    }
    tracer?.call(
      DshTraceEntry(
        'in',
        'rpc',
        response.contentType == 'multipart/form-data'
            ? {'endpoint': endpoint, 'binaryBytes': response.body.length}
            : {'endpoint': endpoint, 'body': decoded},
      ),
    );
    return readRpcEnvelope(decoded, rpcId, endpoint);
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    final socket = await connection.connectWebSocket(remoteMuxPath);
    final pingInterval = _isDirectLoopback(connection) ? options.loopbackPingInterval : options.pingInterval;
    return _WebSocketMuxLink(socket, tracer, pingInterval);
  }

  @override
  Future<void> close() async => connection.close();
}

bool _isDirectLoopback(DshConnection connection) => connection.hostHeader == null && isLoopbackHost(connection.baseUri);

class _WebSocketMuxLink implements DshMuxLink {
  _WebSocketMuxLink(this._socket, this._tracer, Duration? pingInterval) {
    _socket.pingInterval = pingInterval;
  }

  final WebSocket _socket;
  final DshTracer? _tracer;
  DshMuxLossHandler? _onLost;
  bool _lost = false;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    _onLost = onLost;
    final frames = _socket.asyncMap((data) => _lost ? null : _decodeMuxFrame(data));
    frames.listen(
      (decoded) {
        if (_lost) return;
        final frame = asMap(decoded);
        final streamId = asString(frame?['streamId']);
        final type = asString(frame?['type']);
        if (frame == null ||
            streamId == null ||
            streamId.isEmpty ||
            (type != 'item' && type != 'end' && type != 'error')) {
          _protocolFailure('invalid Remote stream frame');
          return;
        }
        _tracer?.call(DshTraceEntry('in', 'mux', frame));
        onFrame(frame);
      },
      onError: (Object error) {
        if (error is DshProtocolException) {
          _protocolFailure(error.message);
        } else {
          _lose(DshCarrierLostException('WebSocket error: $error'), null);
        }
      },
      onDone: () => _lose(
        DshCarrierLostException(
          'WebSocket closed (${_socket.closeCode ?? 'no code'} ${_socket.closeReason ?? ''})'.trim(),
        ),
        null,
      ),
      cancelOnError: true,
    );
  }

  void _lose(DshCarrierLostException failure, Object? cause) {
    if (_lost) return;
    _lost = true;
    _onLost?.call(failure, cause);
  }

  void _protocolFailure(String reason) {
    _lose(DshCarrierLostException('protocol failure: $reason'), DshProtocolException(reason));
    unawaited(_socket.close(4002, 'invalid Remote stream frame'));
  }

  void _send(Map<String, Object?> frame) {
    _tracer?.call(DshTraceEntry('out', 'mux', frame));
    _socket.add(jsonEncode(frame));
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) =>
      _send({'type': 'open', 'streamId': streamId, 'endpoint': endpoint, 'payload': payload});

  @override
  void sendItem(String streamId, Object? value) => _send({'type': 'item', 'streamId': streamId, 'value': value});

  @override
  void endUplink(String streamId) => _send({'type': 'end', 'streamId': streamId});

  @override
  void cancel(String streamId) => _send({'type': 'cancel', 'streamId': streamId});

  @override
  Future<void> close(int code, String reason) async {
    _lost = true;
    await _socket.close(code, reason);
  }
}

FutureOr<Object?> _decodeMuxFrame(Object? data) {
  if (data is! String) throw const DshProtocolException('binary WebSocket message');
  return _decodeJsonText(data);
}

const _largeJson = 1024 * 1024;
final _utf8Json = const Utf8Decoder(allowMalformed: true).fuse(json.decoder);

Object? _parseJsonBody(List<int> bytes) {
  try {
    return _utf8Json.convert(bytes);
  } on FormatException {
    return null;
  }
}

FutureOr<Object?> _decodeJsonBody(Uint8List bytes) {
  if (bytes.length < _largeJson) return _parseJsonBody(bytes);
  return Isolate.run(() => _parseJsonBody(bytes), debugName: 'dsh-large-json');
}

FutureOr<Object?> _decodeJsonText(String text) {
  if (text.length < _largeJson) return tryDecodeJson(text);
  return Isolate.run(() => tryDecodeJson(text), debugName: 'dsh-large-json');
}
