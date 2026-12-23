import 'dart:async';

import 'endpoint_compat.dart';
import 'session_api.dart';

Stream<T?> watchMcpRemote<T>(DshClient client, String endpoint, T Function(Object?) read) {
  final controller = StreamController<T?>();
  void fail(Object error, StackTrace stack) {
    if (client.isOptionalEndpointAbsent(error, endpoint)) {
      controller.add(null);
    } else {
      controller.addError(error, stack);
    }
    unawaited(controller.close());
  }

  controller.onListen = () {
    try {
      if (!client.supportsEndpoint(endpoint)) {
        controller.add(null);
        unawaited(controller.close());
        return;
      }
      final subscription = client.mux
          .open(endpoint, const {})
          .items
          .map(read)
          .listen(controller.add, onError: fail, onDone: controller.close, cancelOnError: true);
      controller
        ..onPause = subscription.pause
        ..onResume = subscription.resume
        ..onCancel = subscription.cancel;
    } on Object catch (error, stack) {
      fail(error, stack);
    }
  };
  return controller.stream;
}
