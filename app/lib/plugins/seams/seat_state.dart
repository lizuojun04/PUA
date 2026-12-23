import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/engine_settings_state.dart';
import '../../state/hosts_state.dart';
import '../../state/plugins_state.dart';
import '../../ui/plugins/islands/island_host.dart' show liveIslandBudgetProvider;
import '../../ui/plugins/seats/seat_island.dart';
import '../../ui/plugins/seats/seat_links.dart';
import '../../ui_config/ui_config_state.dart' show uiConfigProvider, uiSeatOverridesProvider;
import '../native/native_state.dart' show nativePanelsProvider;
import 'seat_inventory.dart';
import 'seat_models.dart';
import 'seat_planner.dart';
import 'seat_preferences.dart';
import 'slot_catalog.dart' show Slots;


final webBootProvider = FutureProvider.autoDispose<WebBootGraph?>((ref) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.canReadWebBoot) return null;
  ref.watch(installedPluginsProvider.select((s) => s.value));
  try {
    return await client.readWebBoot();
  } on DshException {
    return null;
  }
});

final bridgeInventoryProvider = FutureProvider.autoDispose<BridgeInventory?>((ref) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.canReadWebBoot) return null;
  ref.watch(installedPluginsProvider.select((s) => s.value));
  try {
    return await client.readBridgeInventory();
  } on DshException {
    return null;
  }
});

final seatInventoryProvider = Provider.autoDispose<SeatInventory?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
  if (client == null || bundles == null) return null;
  final boot = ref.watch(webBootProvider.select((s) => s.value));
  final bridge = ref.watch(bridgeInventoryProvider.select((s) => s.value));
  final namespaces = ref.watch(engineSettingsProvider.select((s) => s.value?.namespaces));
  return SeatInventory.from(
    ClientInventory.combine(bundles: bundles, boot: boot, bridge: bridge),
    namespaces: namespaces,
    webReachable: client.canReadWebBoot,
    nativePanels: ref.watch(nativePanelsProvider),
  );
});


final slotAdapterRegistryProvider = Provider<SlotAdapterRegistry>((ref) => SlotAdapterRegistry.standard());

final islandBudgetProvider = Provider<IslandBudget>((ref) => ref.watch(liveIslandBudgetProvider));

final seatRouteGuardReportProvider = Provider.family<bool?, HostRef>((ref, host) {
  if (ref.watch(activeHostProvider) != host) return null;
  return ref.watch(bridgeInventoryProvider.select((s) => s.value?.routeGuard));
});

final seatOverridesProvider = Provider<SeatOverrides>((ref) {
  final host = ref.watch(activeHostProvider);
  final preferences = ref.watch(seatPreferencesProvider)[seatPreferenceHostKey(host)] ?? const <String, bool>{};
  final configured = ref.watch(uiSeatOverridesProvider);
  final restored = ref.watch(uiConfigProvider(host).select((s) => s.restored));
  return SeatOverrides({
    ...configured.bySlot,
    Slots.shellOverlay: {
      for (final entry in preferences.entries)
        if (!entry.value) entry.key: SeatOverride.hidden else if (restored) entry.key: SeatOverride.island,
      ...?configured.bySlot[Slots.shellOverlay],
    },
  });
});

typedef IslandSeatBuilder = Widget Function(
  BuildContext context,
  IslandSpec spec,
  List<SeatItem> items,
  WidgetBuilder fallback,
);

typedef WebLinkSeatBuilder = Widget Function(BuildContext context, SeatContext seat, SeatItem item);

@immutable
class SeatRenderers {
  const SeatRenderers({this.island, this.webLink});

  final IslandSeatBuilder? island;
  final WebLinkSeatBuilder? webLink;
}

final seatRenderersProvider = Provider<SeatRenderers>(
  (ref) => SeatRenderers(
    island: (context, spec, items, fallback) => SeatIslandView(spec: spec, items: items, fallback: fallback),
    webLink: (context, seat, item) => SeatWebLink(seat: seat, item: item),
  ),
);


@immutable
class SeatRequest {
  const SeatRequest({required this.slot, required this.placement, this.sessionId, this.package, this.cell});

  final String slot;
  final SeatPlacement placement;
  final String? sessionId;
  final String? package;
  final String? cell;

  @override
  bool operator ==(Object other) =>
      other is SeatRequest &&
      other.slot == slot &&
      other.placement == placement &&
      other.sessionId == sessionId &&
      other.package == package &&
      other.cell == cell;

  @override
  int get hashCode => Object.hash(slot, placement, sessionId, package, cell);
}

@immutable
class SeatPlan {
  const SeatPlan(this.seat, this.items);

  final SeatContext seat;
  final List<SeatItem> items;

  List<SeatItem> get visible => [
    for (final item in items)
      if (item.mode != SeatMode.hidden) item,
  ];

  bool get isEmpty => visible.isEmpty;
}

final seatPlanProvider = Provider.autoDispose.family<SeatPlan, SeatRequest>((ref, request) {
  final host = ref.watch(activeHostProvider);
  final inventory = ref.watch(seatInventoryProvider);
  final seat = SeatContext(
    host: host,
    sessionId: request.sessionId,
    placement: request.placement,
    webAvailable: inventory?.webReachable ?? false,
  );
  if (inventory == null) return SeatPlan(seat, const []);
  final isolatedPage = const {
    Slots.sidebarFooter,
    Slots.settingsPluginsTab,
    Slots.pluginDetailSection,
  }.contains(request.slot);
  if (isolatedPage && inventory.occupancyStale) return SeatPlan(seat, const []);
  final occupants = inventory
      .occupantsFor(request.slot, package: request.package, cell: request.cell)
      .where((o) => !isolatedPage || (inventory.packages.containsKey(o.package) && inventory.infoOf(o.package).enabled))
      .toList();
  final items = ref
      .watch(slotAdapterRegistryProvider)
      .plan(
        request.slot,
        occupants,
        seat,
        budget: ref.watch(islandBudgetProvider),
        overrides: ref.watch(seatOverridesProvider),
        inventory: inventory,
      );
  return SeatPlan(seat, items);
});
