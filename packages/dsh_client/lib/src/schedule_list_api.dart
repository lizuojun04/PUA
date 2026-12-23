library;

import 'features_api.dart';
import 'session_api.dart';

extension SessionSchedulesApi on DshClient {
  Future<List<ScheduleTask>> sessionSchedules(String sessionId) async => [
    for (final task in await scheduleCatalog())
      if (task.active &&
          (task.usesTargetProtocol ? task.involvedSessionIds.contains(sessionId) : task.sessionId == sessionId))
        task,
  ];
}
