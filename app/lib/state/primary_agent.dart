import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'agent_known_state.dart';
import 'host_projection.dart';
import 'hosts_state.dart';

final primaryAgentProvider = AsyncNotifierProvider<PrimaryAgent, String?>(PrimaryAgent.new);

class PrimaryAgent extends AsyncNotifier<String?> {
  @override
  Future<String?> build() async => ref.watch(hostPreferencesProvider)?['defaultAgent'] as String?;

  Future<bool> select(String? choice) async {
    final host = ref.read(activeHostProvider);
    try {
      final prefs = await changeHostPreferences(ref, {'defaultAgent': choice});
      if (ref.mounted && ref.read(activeHostProvider) == host) state = AsyncData(prefs['defaultAgent'] as String?);
      return true;
    } on DshException {
      return false;
    }
  }
}

void startPrimaryChat(WidgetRef ref) {
  final selected = ref.read(primaryAgentProvider).value;
  final current = ref.read(activeAgentBackendProvider);
  final target = ref.read(knownAgentsProvider).any((agent) => agent.id == selected) ? selected : current;
  if (target != current) {
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(target));
  }
  if (target != null) unawaited(ref.read(agentChatProvider.notifier).newChat());
}
