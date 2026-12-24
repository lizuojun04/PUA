import 'host_projection.dart';

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'connection_state.dart';

final agentLiveProvider = FutureProvider.autoDispose<List<AgentLiveSession>>((ref) async {
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection == null || !connection.client.canReachAgentBackends) return const [];
  final view = ref.watch(hostProjectionProvider).value;
  if (view != null) return view.live;
  ref.watch(agentChatProvider.select((v) => (v.session?.key, v.running)));
  return (await connection.client.agentBackends(only: const [])).live;
});

final agentHostSettingsProvider = FutureProvider.autoDispose<AgentHostSettings?>((ref) async {
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection == null || !connection.client.canReachAgentBackends) return null;
  ref.watch(hostConfigProvider);
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.settings();
  } on DshException {
    return null;
  } finally {
    unawaited(channel.dispose());
  }
});

Future<String?> setAgentHostSettings(WidgetRef ref, {int? idleMinutes, int? maxLive, bool? scanWsl}) async {
  final connection = ref.read(activeConnectionProvider).value;
  if (connection == null) return '';
  final channel = connection.client.openAgentChannel();
  try {
    await channel.settings(idleMinutes: idleMinutes, maxLive: maxLive, scanWsl: scanWsl);
    ref.invalidate(agentHostSettingsProvider);
    return null;
  } on DshException catch (error) {
    return error.message;
  } finally {
    unawaited(channel.dispose());
  }
}

Future<String?> endAgentSessions(WidgetRef ref, Iterable<String> keys, {bool all = false}) async {
  final connection = ref.read(activeConnectionProvider).value;
  if (connection == null) return '';
  final channel = connection.client.openAgentChannel();
  String? failure;
  try {
    if (all) {
      try {
        await channel.closeAll();
        return null;
      } on DshRemoteException catch (_) {}
    }
    for (final key in keys) {
      try {
        await channel.close(key);
      } on DshRemoteException catch (error) {
        if (error.code != 'agent-backends/not-live') failure ??= error.message;
      } on DshException catch (error) {
        failure ??= error.message;
      }
    }
  } on DshException catch (error) {
    failure ??= error.message;
  } finally {
    unawaited(channel.dispose());
    ref.invalidate(agentLiveProvider);
  }
  return failure;
}
