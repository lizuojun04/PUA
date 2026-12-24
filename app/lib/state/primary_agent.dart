import 'host_projection.dart';

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'agent_known_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'mobile_runtime.dart';
import 'sessions_state.dart';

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
  final connection = ref.read(activeConnectionProvider).value;
  final target = switch (selected) {
    'dsh' when connection?.isLocal == false && connection?.hasDsh == false => acpDshBackendId,
    'dsh' when connection?.isLocal == true && ref.read(mobileRuntimeProvider) != null => bundledAgentId,
    'dsh' when connection?.hasDsh == true || connection?.isLocal == true => null,
    final id?
        when connection?.client.canReachAgentBackends == true &&
            ref.read(knownAgentsProvider).any((agent) => agent.id == id) =>
      id,
    _ => current,
  };
  if (target != current || (target == null && connection?.isLocal == true && connection?.hasDsh == false)) {
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(target));
  }
  if (target == null) {
    ref.read(currentSessionProvider.notifier).select(null);
  } else {
    unawaited(ref.read(agentChatProvider.notifier).newChat());
  }
}
