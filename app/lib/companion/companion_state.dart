import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/hosts_state.dart';

/// Keep private sessions from older installs out of ordinary chats and shortcuts.
/// Never open the room database or give these IDs special phone permissions.
final companionSessionsProvider = FutureProvider<Map<String, String>>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString('companion_sessions');
  if (raw == null) return const {};
  final bindings = jsonDecode(raw) as Map<String, dynamic>;
  return {
    for (final MapEntry(:key, :value) in bindings.entries)
      if (value case {'id': final String id}) key: id,
  };
});

final companionSessionFilterProvider = Provider<bool Function(HostRef host, String sessionId)>((ref) {
  final bindings = ref.watch(companionSessionsProvider).value;
  if (bindings == null || bindings.isEmpty) return (_, _) => false;
  return (host, sessionId) {
    final key = '${host.kind.name}:${host.id}';
    final prefix = 'character:${jsonEncode(key)}:';
    return bindings.entries.any((entry) =>
        entry.value == sessionId && (entry.key == key || entry.key.startsWith(prefix)));
  };
});
