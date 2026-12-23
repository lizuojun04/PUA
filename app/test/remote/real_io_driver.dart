import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

Future<T?> driveRealIo<T>(WidgetTester tester, Future<T> Function() operation) async {
  final caller = StackTrace.current;
  final done = Completer<void>();
  T? value;
  Object? failure;
  StackTrace? failureStack;
  final deadline = Stopwatch()..start();
  await tester.runAsync(() async {
    unawaited(Future<T>.sync(operation).then<void>((result) {
      value = result;
      done.complete();
    }, onError: (Object error, StackTrace stack) {
      failure = error;
      failureStack = stack;
      done.complete();
    }));
  });
  while (!done.isCompleted) {
    if (deadline.elapsed >= const Duration(seconds: 8)) {
      Error.throwWithStackTrace(
        TimeoutException('Real I/O / widget completion gate did not settle', const Duration(seconds: 8)),
        caller,
      );
    }
    await tester.pump();
    await tester.runAsync(() async {
      await Future.any<void>([done.future, Future<void>.delayed(Duration.zero)]);
    });
  }
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  return value;
}
