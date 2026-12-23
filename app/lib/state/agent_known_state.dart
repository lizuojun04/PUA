import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

const acpDshBackendId = 'acp:dsh';

bool hostHasNativeDsh({required bool? connectionHasDsh}) => connectionHasDsh ?? true;

@immutable
class AgentEngineOption {
  const AgentEngineOption({
    required this.backendId,
    required this.iconId,
    required this.label,
    this.signInMissing = false,
  });

  final String? backendId;

  final String iconId;
  final String label;
  final bool signInMissing;

  @override
  bool operator ==(Object other) =>
      other is AgentEngineOption &&
      other.backendId == backendId &&
      other.iconId == iconId &&
      other.label == label &&
      other.signInMissing == signInMissing;

  @override
  int get hashCode => Object.hash(backendId, iconId, label, signInMissing);
}

List<KnownAgent> knownAgentsFromBackends(Iterable<AgentBackendInfo> backends) => [
  for (final b in backends)
    if (b.installed) KnownAgent(id: b.id, label: b.label, signInMissing: b.signInMissing),
];

List<AgentEngineOption> resolveAgentEngineOptions({
  required List<KnownAgent> known,
  required String dshLabel,
  required bool hasNativeDsh,
}) {
  if (known.isEmpty) return const [];
  final native = known.any((agent) => agent.id == 'dsh');
  if (!hasNativeDsh || native) {
    return [
      for (final agent in known)
        if (!native || agent.id != acpDshBackendId)
          AgentEngineOption(
            backendId: agent.id,
            iconId: agent.id,
            label: agent.label,
            signInMissing: agent.signInMissing,
          ),
    ];
  }
  final others = known.where((agent) => agent.id != acpDshBackendId);
  if (others.isEmpty) return const [];
  return [
    AgentEngineOption(backendId: null, iconId: 'dsh', label: dshLabel),
    for (final agent in others)
      AgentEngineOption(backendId: agent.id, iconId: agent.id, label: agent.label, signInMissing: agent.signInMissing),
  ];
}

@immutable
class KnownAgent {
  const KnownAgent({required this.id, required this.label, this.signInMissing = false});

  final String id;
  final String label;
  final bool signInMissing;

  @override
  bool operator ==(Object other) =>
      other is KnownAgent && other.id == id && other.label == label && other.signInMissing == signInMissing;

  @override
  int get hashCode => Object.hash(id, label, signInMissing);
}

class KnownAgents extends Notifier<List<KnownAgent>> {
  late HostRef _host;
  int _generation = 0;

  static String _key(HostRef host) => 'agent_known.${host.kind.name}.${host.id}';

  @override
  List<KnownAgent> build() {
    final host = _host = ref.watch(activeHostProvider);
    final generation = ++_generation;
    unawaited(() async {
      try {
        final stored = (await SharedPreferences.getInstance()).getString(_key(host));
        if (stored == null || !ref.mounted || _generation != generation) return;
        state = [
          for (final row in jsonDecode(stored) as List)
            KnownAgent(
              id: (row as Map)['id'] as String,
              label: row['label'] as String,
              signInMissing: row['signInMissing'] == true,
            ),
        ];
      } catch (_) {}
    }());
    return const [];
  }

  void keep(List<AgentBackendInfo> backends) {
    ++_generation;
    final next = <KnownAgent>[];
    for (final backend in backends) {
      final previous = backend.isChecking ? state.where((agent) => agent.id == backend.id).firstOrNull : null;
      if (previous != null) {
        next.add(previous);
      } else if (backend.installed) {
        next.add(KnownAgent(id: backend.id, label: backend.label, signInMissing: backend.signInMissing));
      }
    }
    if (listEquals(next, state)) return;
    state = next;
    final host = _host;
    unawaited(() async {
      try {
        await (await SharedPreferences.getInstance()).setString(
          _key(host),
          jsonEncode([
            for (final a in next) {'id': a.id, 'label': a.label, if (a.signInMissing) 'signInMissing': true},
          ]),
        );
      } catch (_) {}
    }());
  }
}

final knownAgentsProvider = NotifierProvider<KnownAgents, List<KnownAgent>>(KnownAgents.new);
