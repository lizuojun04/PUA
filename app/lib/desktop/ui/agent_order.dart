import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/agent_known_state.dart';
import '../../state/hosts_state.dart';

final desktopAgentOrder = NotifierProvider<DesktopAgentOrder, List<String>>(DesktopAgentOrder.new);

class DesktopAgentOrder extends Notifier<List<String>> {
  late String _key;
  @override
  List<String> build() {
    final host = ref.watch(activeHostProvider);
    final key = _key = 'desktop_agent_order.${host.kind.name}.${host.id}';
    unawaited(
      SharedPreferences.getInstance().then((prefs) {
        if (ref.mounted && _key == key && state.isEmpty) state = prefs.getStringList(key) ?? [];
      }),
    );
    return [];
  }

  Future<void> move(List<AgentEngineOption> options, int from, int to) async {
    if (from == to) return;
    final ids = options.map((o) => o.iconId).toList();
    ids.insert(to, ids.removeAt(from));
    // A partial scan must not forget the position of a temporarily absent agent.
    var indexInOrder = 0;
    final previous = state;
    state = [
      for (final id in previous)
        if (!ids.contains(id)) id else ids[indexInOrder++],
      ...ids.skip(indexInOrder),
    ];
    final key = _key, order = state;
    await (await SharedPreferences.getInstance()).setStringList(key, order);
  }
}
