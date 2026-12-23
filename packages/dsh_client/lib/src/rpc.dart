library;

import 'carrier.dart';
import 'errors.dart';

sealed class RpcResult {
  const RpcResult();
}

final class RpcOk extends RpcResult {
  const RpcOk(this.value);

  final Object? value;
}

final class RpcError extends RpcResult {
  const RpcError(this.error);
  final DshRemoteException error;
}

final RegExp _segment = RegExp(r'^[A-Za-z0-9_$.-]+$');

void checkRemoteEndpoint(String endpoint) {
  final segments = endpoint.split('/');
  if (segments.isEmpty || segments.any((s) => s.isEmpty || s == '.' || s == '..' || !_segment.hasMatch(s))) {
    throw ArgumentError.value(endpoint, 'endpoint', 'invalid Remote endpoint');
  }
}

class DshRpc {
  DshRpc(this.carrier);

  final DshCarrier carrier;

  Future<Object?> call(String endpoint, [Map<String, Object?> args = const {}, Duration? timeout]) async {
    final result = await callResult(endpoint, args, timeout: timeout);
    return switch (result) {
      RpcOk(:final value) => value,
      RpcError(:final error) => throw error,
    };
  }

  Future<RpcResult> callResult(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    checkRemoteEndpoint(endpoint);
    return carrier.call(endpoint, args, timeout: timeout);
  }
}
