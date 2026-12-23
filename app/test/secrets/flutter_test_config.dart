import 'dart:async';

import 'package:dsh_app/performance/performance_state.dart';

import '../support/quiet_performance.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  PerformanceChannel.create = QuietPerformanceChannel.new;
  await testMain();
}
