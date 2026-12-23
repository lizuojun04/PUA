import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../runtime/runtime_state.dart';
import 'time_zones.dart';
import 'connection_state.dart';
import 'sessions_state.dart';
import 'settings_state.dart';

final deviceTimeZoneProvider = FutureProvider<String>((ref) => detectDeviceTimeZone());

final hostWorkspacesProvider = FutureProvider.autoDispose<List<Workspace>>((ref) async {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null) return const [];
  final first = StreamIterator(client.watchWorkspaces().where((u) => u is WorkspaceBaseline));
  ref.onDispose(() => unawaited(first.cancel()));
  try {
    if (!await first.moveNext().timeout(const Duration(seconds: 6))) return const [];
    return (first.current as WorkspaceBaseline).workspaces;
  } on Object {
    return const [];
  } finally {
    await first.cancel();
  }
});

class ConversationPlan {
  const ConversationPlan({this.workspaceId, this.model});

  final String? workspaceId;

  final ModelSelection? model;
}

Future<String> startConversation(WidgetRef ref, ConversationPlan plan) async {
  final conn = ref.read(activeConnectionProvider).value;
  if (conn == null) throw const DshClosedException('not connected');
  final String id;
  if (plan.workspaceId == null) {
    id = await ref.read(sessionsProvider.notifier).create();
  } else {
    id = (await conn.client.createSession(workspaceId: plan.workspaceId)).sessionId;
    final safeMode = ref.read(localRuntimeProvider).status.inSafeMode;
    if (conn.isLocal && !safeMode && ref.read(settingsProvider).autoApproveCommands) {
      try {
        await conn.client.setPermissionPreset(id, 'danger-full-access');
      } on Object catch (_) {}
    }
    unawaited(ref.read(sessionsProvider.notifier).refresh());
  }
  if (plan.model case final model?) {
    await conn.client.setModel(
      id,
      provider: model.provider,
      model: model.model,
      reasoningEffort: model.reasoningEffort,
    );
  }
  return id;
}

String scheduleCreateRequest({
  required String title,
  required String prompt,
  required ScheduleTiming timing,
  required String rule,
}) {
  final args = const JsonEncoder.withIndent('  ')
      .convert(scheduleCreateArguments(title: title, prompt: prompt, timing: timing));
  return appL10n.stateScheduleCreatePrompt(title, rule, args);
}

class ScheduleCreateFailure implements Exception {
  const ScheduleCreateFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

Future<ScheduleTask> requestSchedule(
  DshClient client, {
  required String sessionId,
  required String title,
  required String request,
  String? timeZone,
  Duration timeout = const Duration(minutes: 2),
  Duration poll = const Duration(seconds: 4),
  Duration settle = const Duration(seconds: 2),
}) async {
  final known = {for (final t in await client.scheduleCatalog()) t.id};
  final done = Completer<ScheduleTask>();
  done.future.ignore();
  var running = false;
  Timer? idle;

  void fail(String message) {
    if (!done.isCompleted) done.completeError(ScheduleCreateFailure(message));
  }

  Future<void> check() async {
    if (done.isCompleted) return;
    try {
      final fresh = [
        for (final t in await client.scheduleCatalog())
          if (t.sessionId == sessionId && !known.contains(t.id)) t,
      ];
      final match = fresh.where((t) => t.title == title).firstOrNull ?? fresh.firstOrNull;
      if (match != null && !done.isCompleted) done.complete(match);
    } on Object catch (_) {}
  }

  final events = client.hostEvents.listen((event) {
    switch (event) {
      case UnknownHostEvent(event: 'schedule/changed'):
        unawaited(check());
      case SessionStatusEvent(sessionId: final id, running: true) when id == sessionId:
        running = true;
        idle?.cancel();
      case SessionStatusEvent(sessionId: final id, running: false) when id == sessionId && running:
        idle?.cancel();
        idle = Timer(settle, () async {
          await check();
          fail(appL10n.stateScheduleNotCreated);
        });
      case SessionErrorEvent(sessionId: final id) when id == sessionId:
        fail(appL10n.stateScheduleChatFailed);
      default:
        break;
    }
  });
  final timer = Timer.periodic(poll, (_) => unawaited(check()));
  try {
    await client.prompt(sessionId, request, timeZone: timeZone);
    return await done.future.timeout(
      timeout,
      onTimeout: () => throw ScheduleCreateFailure(appL10n.stateScheduleResultPending),
    );
  } finally {
    timer.cancel();
    idle?.cancel();
    unawaited(events.cancel());
  }
}

Future<void> runScheduleNow(DshClient client, ScheduleTask task, {String? timeZone}) =>
    client.runScheduledTask(task, timeZone: timeZone);
