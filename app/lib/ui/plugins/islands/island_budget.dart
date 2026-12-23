import 'package:flutter/foundation.dart';

import '../../../plugins/seams/seat_models.dart';
import 'island_messages.dart';
import 'island_platform.dart';

abstract final class IslandBudgetRules {
  static const firstIslandMb = 200;
  static const extraIslandMb = 30;

  static const singleIslandAboveMb = 150;

  static const twoIslandsFromGb = 5.5;
  static const threeIslandsFromGb = 9.5;

  static const hiddenGrace = Duration(seconds: 30);

  static const backgroundGrace = Duration(seconds: 60);

  static const failureMemory = Duration(minutes: 10);

  static const transientFailureMemory = Duration(seconds: 30);

  static Duration? memoryFor(IslandFailure failure) => switch (failure) {
    IslandFailure.slotMissing || IslandFailure.empty || IslandFailure.boot => failureMemory,
    IslandFailure.timeout || IslandFailure.load || IslandFailure.crash => transientFailureMemory,
    IslandFailure.evicted || IslandFailure.renderer => null,
  };
}

int maxLiveIslands(IslandDevice device, {int islandMb = IslandBudgetRules.extraIslandMb}) {
  if (device.lowRam || device.totalMem <= 0) return 1;
  if (islandMb > IslandBudgetRules.singleIslandAboveMb) return 1;
  final gb = device.totalMem / (1024 * 1024 * 1024);
  if (gb >= IslandBudgetRules.threeIslandsFromGb) return 3;
  if (gb >= IslandBudgetRules.twoIslandsFromGb) return 2;
  return 1;
}

@immutable
class LiveIsland {
  const LiveIsland({required this.key, required this.form, required this.visible, required this.lastSeen});
  final String key;
  final IslandForm form;
  final bool visible;
  final DateTime lastSeen;
}

int islandRank(IslandForm form, bool visible) {
  if (form == IslandForm.probe) return 0;
  if (!visible) return 1;
  if (form == IslandForm.overlay) return 2;
  return 3;
}

List<String>? evictionsFor(IslandForm form, List<LiveIsland> live, int max, {String? key}) {
  if (key != null && live.any((i) => i.key == key)) return const [];
  final excess = live.length + 1 - max;
  if (excess <= 0) return const [];
  final rank = islandRank(form, true);
  final candidates =
      [
        for (final i in live)
          if (islandRank(i.form, i.visible) < rank) i,
      ]..sort((a, b) {
        final r = islandRank(a.form, a.visible).compareTo(islandRank(b.form, b.visible));
        return r != 0 ? r : a.lastSeen.compareTo(b.lastSeen);
      });
  if (candidates.length < excess) return null;
  return [for (final i in candidates.take(excess)) i.key];
}

@immutable
class IslandBudgetSnapshot implements IslandBudget {
  const IslandBudgetSnapshot({
    required this.supported,
    required this.max,
    required this.live,
    this.rendererLost = false,
    this.failed = const {},
    this.allowHost,
  });

  final bool supported;
  final int max;
  final List<LiveIsland> live;

  final bool rendererLost;

  final Set<String> failed;

  final bool Function(IslandSpec spec)? allowHost;

  @override
  bool canOpen(IslandSpec spec) {
    if (!supported || rendererLost) return false;
    if (!(allowHost?.call(spec) ?? false)) return false;
    if (failed.contains(spec.key)) return false;
    return evictionsFor(spec.form, live, max, key: spec.key) != null;
  }
}
