import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

/// Each adapter uses its own identifier for the same upstream model. Keep
/// unqualified names for display and translate only at the adapter boundary.
List<AgentOption> channelModelOptions(String backend, ModelChannel channel) {
  final options = <String, AgentOption>{};
  for (final raw in [?channel.modelSlots['default'], ...channel.models]) {
    final label = backend == 'claude' ? raw : raw.replaceFirst(RegExp(r'\[1m\]$', caseSensitive: false), '');
    final id = switch (backend) {
      'acp:dsh' => jsonEncode(['pua', label]),
      'dsh' => 'pua/$label',
      'acp:opencode' => 'dsh-go-${channel.id}/$label',
      _ => label,
    };
    options[id] = AgentOption(id: id, label: label);
  }
  return options.values.toList();
}

String? resolveChatModel(List<AgentOption> options, String? choice) {
  if (choice == null) return null;
  if (options.any((m) => m.id == choice)) return choice;
  return options.where((m) => m.label == choice || m.id.endsWith('/$choice')).firstOrNull?.id;
}
