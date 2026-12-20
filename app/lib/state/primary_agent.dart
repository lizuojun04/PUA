import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agent_backend_state.dart';
import 'agent_known_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'mobile_runtime.dart';
import 'sessions_state.dart';

/// A new chat and returning to a previous chat are different choices.
/// Null follows the active engine, 'dsh' explicitly selects native DSH.
final primaryAgentProvider = AsyncNotifierProvider<PrimaryAgent, String?>(PrimaryAgent.new);

class PrimaryAgent extends AsyncNotifier<String?> {
  String _key(HostRef host) => 'primary_agent.${host.kind.name}.${host.id}';

  @override
  Future<String?> build() async {
    final key = _key(ref.watch(activeHostProvider));
    return (await SharedPreferences.getInstance()).getString(key);
  }

  Future<bool> select(String? choice) async {
    final host = ref.read(activeHostProvider);
    final prefs = await SharedPreferences.getInstance();
    final saved = choice == null ? await prefs.remove(_key(host)) : await prefs.setString(_key(host), choice);
    if (saved && ref.mounted && ref.read(activeHostProvider) == host) state = AsyncData(choice);
    return saved;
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
    // Switching engines initiates restore. A new conversation supersedes that restore.
    unawaited(ref.read(agentChatProvider.notifier).newChat());
  }
}
