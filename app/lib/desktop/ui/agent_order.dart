import 'dart:async';

import 'package:flutter/material.dart';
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

  Future<void> move(List<AgentEngineOption> options, String from, String to) async {
    final ids = options.map((o) => o.iconId).toList();
    final index = ids.indexOf(to);
    if (index < 0 || !ids.remove(from)) return;
    ids.insert(index, from);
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

class AgentDragSlot extends ConsumerWidget {
  const AgentDragSlot({super.key, required this.options, required this.option, required this.child});
  final List<AgentEngineOption> options;
  final AgentEngineOption option;
  String get id => option.iconId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DragTarget<AgentEngineOption>(
    onWillAcceptWithDetails: (event) => event.data.iconId != id,
    onAcceptWithDetails: (event) =>
        unawaited(ref.read(desktopAgentOrder.notifier).move(options, event.data.iconId, id)),
    builder: (context, candidates, rejected) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(99),
        color: candidates.isEmpty ? null : Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
      ),
      child: Draggable<AgentEngineOption>(
        data: option,
        feedback: Material(type: MaterialType.transparency, child: child),
        childWhenDragging: Opacity(opacity: 0.35, child: child),
        child: child,
      ),
    ),
  );
}
