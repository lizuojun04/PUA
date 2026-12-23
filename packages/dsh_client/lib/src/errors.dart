library;

import 'json.dart';

sealed class DshException implements Exception {
  const DshException(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

final class DshRemoteException extends DshException {
  const DshRemoteException(this.code, String message, [this.details = const {}]) : super(message);

  factory DshRemoteException.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DshRemoteException(
      asString(map['code']) ?? 'unknown',
      asString(map['message']) ?? 'Host returned an error without a message',
      asMapOrEmpty(map['details']),
    );
  }

  final String code;
  final JsonMap details;

  bool get isGatewayError => code.startsWith('gateway/');

  @override
  String toString() => 'DshRemoteException($code): $message';
}

final class DshHttpException extends DshException {
  const DshHttpException(this.statusCode, String message, {this.body = ''}) : super(message);

  final int statusCode;
  final String body;

  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;

  @override
  String toString() => 'DshHttpException($statusCode): $message';
}

final class DshTransportException extends DshException {
  const DshTransportException(super.message, [this.cause]);
  final Object? cause;
}

final class DshProtocolException extends DshException {
  const DshProtocolException(super.message);
}

final class DshCarrierLostException extends DshException {
  const DshCarrierLostException(super.message);
}

final class DshCarrierRefusedException extends DshException {
  const DshCarrierRefusedException(this.code, String message) : super(message);

  final String code;

  @override
  String toString() => 'DshCarrierRefusedException($code): $message';
}

final class DshClosedException extends DshException {
  const DshClosedException([super.message = 'closed']);
}
