import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'agent_live_state.dart';
import 'agent_settings_state.dart';
import 'model_channels_state.dart';

Future<ModelChannelUseResult> switchAgentChannel(
  WidgetRef ref, {
  required String backend,
  ModelChannel? channel,
}) async {
  final result = await ref.read(modelChannelActionsProvider).switchChannel(backend: backend, channelId: channel?.id);
  await ref.read(agentChatDefaultsProvider(backend).notifier).pick(model: null);
  ref.read(agentBackendsRefreshProvider.notifier).refresh();
  return result;
}

Future<List<AgentLiveSession>> agentLiveSessionsOf(WidgetRef ref, String backend) async {
  ref.invalidate(agentLiveProvider);
  return [
    for (final session in await ref.read(agentLiveProvider.future))
      if (session.backendId == backend) session,
  ];
}

Future<String?> restartAgentSessions(WidgetRef ref, List<AgentLiveSession> sessions) async {
  final onScreen = ref.read(agentChatProvider).session?.key;
  final failure = await endAgentSessions(ref, [for (final session in sessions) session.key]);
  if (failure != null) return failure;
  if (onScreen != null && sessions.any((session) => session.key == onScreen)) await _wakeOnceAsleep(ref, onScreen);
  return null;
}

Future<void> _wakeOnceAsleep(WidgetRef ref, String key) async {
  final asleep = Completer<void>();
  final watch = ref.listenManual(agentChatProvider.select((view) => view.asleep && view.conversationKey == key), (
    _,
    now,
  ) {
    if (now && !asleep.isCompleted) asleep.complete();
  }, fireImmediately: true);
  try {
    await asleep.future.timeout(const Duration(seconds: 10));
  } on TimeoutException {
    return;
  } finally {
    watch.close();
  }
  await ref.read(agentChatProvider.notifier).wake();
}
