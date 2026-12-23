import 'package:dsh_app/performance/performance_state.dart';

class QuietPerformanceChannel extends PerformanceChannel {
  @override
  Future<PerformanceSnapshot> snapshot() => Future.value(const PerformanceSnapshot(loaded: true));
}
