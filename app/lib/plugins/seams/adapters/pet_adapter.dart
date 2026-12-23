import 'package:flutter/widgets.dart';

import '../seat_models.dart';
import '../seat_planner.dart';
import '../slot_catalog.dart';

class PetAdapter implements NativeSlotAdapter {
  const PetAdapter();

  static const protocols = <String>{};

  @override
  String get id => 'pet';

  @override
  Set<String> get slots => const {Slots.shellOverlay};

  @override
  bool canRender(SlotOccupant o, PluginClientInfo info) => protocols.contains(info.pet);

  @override
  NativeCoverage coverage(SlotOccupant o) => NativeCoverage.full;

  @override
  Widget build(BuildContext context, SeatContext seat, SlotOccupant o) => const SizedBox.shrink();
}
