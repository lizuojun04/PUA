import 'errors.dart';
import 'session_api.dart' show DshClient;

bool isRemoteEndpointAbsent(Object error, String endpoint) => switch (error) {
  DshHttpException(statusCode: 404) => true,
  DshRemoteException(code: 'gateway/invocation-unavailable', :final details) => details['endpoint'] == endpoint,
  _ => false,
};

extension OptionalEndpointSupport on DshClient {
  bool isOptionalEndpointAbsent(Object error, String endpoint) =>
      isRemoteEndpointAbsent(error, endpoint) ||
      (carrier.kind == 'remote-relay' &&
          error is DshRemoteException &&
          error.code == 'METHOD_NOT_ALLOWED' &&
          error.details['remote'] == true &&
          error.details['endpoint'] == endpoint);
}
