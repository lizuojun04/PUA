import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';
import 'sessions_state.dart';

final scheduleClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

List<ScheduleTask> soonestFirst(Iterable<ScheduleTask> tasks) {
  final indexed = tasks.indexed.toList();
  indexed.sort((a, b) {
    final at = a.$2.scheduledAt;
    final bt = b.$2.scheduledAt;
    final byTime = switch ((at, bt)) {
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
      (final x?, final y?) => x.compareTo(y),
    };
    return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
  });
  return [for (final (_, task) in indexed) task];
}

final sessionSchedulesProvider = FutureProvider.autoDispose.family<List<ScheduleTask>?, String>((ref, sessionId) async {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null) return null;
  final events = client.hostEvents.listen((event) {
    if (event is HostReadyEvent || (event is UnknownHostEvent && event.event == 'schedule/changed')) {
      ref.invalidateSelf();
    }
  });
  ref.onDispose(() => unawaited(events.cancel()));
  if (client.mux.state != DshConnectionState.connected) return null;
  return soonestFirst(await client.sessionSchedules(sessionId));
}, retry: (_, _) => null);

@immutable
class HeaderSchedules {
  const HeaderSchedules({this.sessionId, this.tasks = const [], this.failed = false});

  final String? sessionId;

  final List<ScheduleTask> tasks;

  final bool failed;

  bool get shown => sessionId != null && tasks.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is HeaderSchedules &&
      other.sessionId == sessionId &&
      other.failed == failed &&
      listEquals(other.tasks, tasks);

  @override
  int get hashCode => Object.hash(sessionId, failed, Object.hashAll(tasks));
}

final headerSchedulesProvider = Provider.autoDispose<HeaderSchedules>((ref) {
  final sessionId = ref.watch(currentSessionProvider);
  if (sessionId == null) return const HeaderSchedules();
  final read = ref.watch(sessionSchedulesProvider(sessionId));
  return HeaderSchedules(sessionId: sessionId, tasks: read.value ?? const [], failed: read.hasError);
});
