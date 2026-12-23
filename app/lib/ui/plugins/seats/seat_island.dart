import 'package:dsh_client/dsh_client.dart' show BridgeInventory, ClientSlotOccupant;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/seams/seams.dart';
import '../../../state/sessions_state.dart';
import '../../features/feature_widgets.dart' show openSessionInChat;
import '../islands/island_view.dart';

class SeatIslandView extends ConsumerWidget {
  const SeatIslandView({super.key, required this.spec, required this.items, required this.fallback});

  final IslandSpec spec;

  final List<SeatItem> items;
  final WidgetBuilder fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(bridgeInventoryProvider.select((s) => s.value));
    return IslandView(
      spec: spec,
      fallback: fallback,
      labels: seatIslandLabels(items, bridge),
      insets: switch (spec.form) {
        IslandForm.page => EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        IslandForm.overlay => EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top,
          bottom: MediaQuery.viewInsetsOf(context).bottom > MediaQuery.paddingOf(context).bottom
              ? MediaQuery.viewInsetsOf(context).bottom
              : MediaQuery.paddingOf(context).bottom,
        ),
        _ => EdgeInsets.zero,
      },
      onOpenSession: (id) async {
        final known = ref.read(sessionsProvider).value?.any((s) => s.sessionId == id) ?? false;
        if (!known || !context.mounted) return false;
        openSessionInChat(context, ref, id);
        return true;
      },
    );
  }
}

List<String> seatIslandLabels(List<SeatItem> items, BridgeInventory? bridge) {
  final names = <String>{};
  void add(String? name) {
    final trimmed = name?.trim();
    if (trimmed != null && trimmed.isNotEmpty) names.add(trimmed);
  }

  for (final item in items) {
    final o = item.occupant;
    add(o.label);
    final reported = bridge?.slots ?? const <String, List<ClientSlotOccupant>>{};
    for (final r in reported[o.slot] ?? const <ClientSlotOccupant>[]) {
      if (r.package == o.package && r.cell == o.cell) r.label?.all.forEach(add);
    }
    final named = switch (o.slot) {
      Slots.main => Slots.panelList,
      Slots.rightPaneTab => Slots.rightPaneTabTitle,
      _ => null,
    };
    if (named == null) continue;
    final entries = [
      for (final r in reported[named] ?? const <ClientSlotOccupant>[])
        if (r.package == o.package) r,
    ];
    final same = entries.where((r) => r.cell == o.cell).toList();
    for (final r in same.isNotEmpty ? same : (entries.length == 1 ? entries : const <ClientSlotOccupant>[])) {
      r.label?.all.forEach(add);
    }
  }
  return [...names];
}
