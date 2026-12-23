import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show CordisPlugin;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/cordis_state.dart';
import '../../../ui/common/list_page_row.dart';
import '../../../ui/cordis/cordis_page.dart' show CordisPluginRow;
import '../../../ui/cordis/cordis_plugin_sheet.dart';
import '../seat_models.dart';
import '../seat_planner.dart';
import '../slot_catalog.dart';

class CordisAdapter implements NativeSlotAdapter {
  const CordisAdapter();

  @override
  String get id => 'cordis';

  @override
  Set<String> get slots => const {Slots.cordisView};

  @override
  bool canRender(SlotOccupant o, PluginClientInfo info) => true;

  @override
  NativeCoverage coverage(SlotOccupant o) => NativeCoverage.partial;

  @override
  Widget build(BuildContext context, SeatContext seat, SlotOccupant o) =>
      CordisSeat(occupant: o, placement: seat.placement);

  static bool matches(CordisPlugin plugin, SlotOccupant o) =>
      plugin.pluginId == o.cell ||
      plugin.pluginId == o.package ||
      plugin.packages.any((p) => p.packageId == o.cell || p.packageId == o.package) ||
      (o.package == 'dyn/${plugin.pluginId}' &&
          plugin.packages.any((p) => o.cell == '${plugin.pluginId}.${p.packageId}'));
}

class CordisSeat extends ConsumerWidget {
  const CordisSeat({super.key, required this.occupant, required this.placement});

  final SlotOccupant occupant;
  final SeatPlacement placement;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plugins = ref.watch(cordisInventoryProvider).value ?? const <CordisPlugin>[];
    final rows = [
      for (final plugin in plugins)
        if (CordisAdapter.matches(plugin, occupant))
          CordisPluginRow(plugin: plugin, onTap: () => unawaited(showCordisPluginSheet(context, plugin))),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    if (placement == SeatPlacement.row) {
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
    }
    return ListPageCard(margin: EdgeInsets.zero, children: rows);
  }
}
