import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../../state/engine_settings/schema_sections.dart' show isPluginForm, schemaSections;
import '../native/native_model.dart' show NativePanel;
import 'seat_models.dart';
import 'slot_catalog.dart';

@immutable
class SeatInventory {
  const SeatInventory({
    this.tier = ClientInventoryTier.bundles,
    this.release,
    this.bootRev,
    this.packages = const {},
    this.occupancy,
    this.occupancyStale = false,
    this.routeGuard = false,
    this.webReachable = false,
    this.nativePanels = const [],
  });

  static const empty = SeatInventory();

  static const nativeCellPrefix = 'pua:';

  static String? nativePanelId(String cell) =>
      cell.startsWith(nativeCellPrefix) ? cell.substring(nativeCellPrefix.length) : null;

  factory SeatInventory.from(
    ClientInventory inventory, {
    Map<String, SettingsNamespaceView>? namespaces,
    bool webReachable = false,
    String locale = 'zh',
    List<NativePanel> nativePanels = const [],
  }) {
    return SeatInventory(
      tier: inventory.tier,
      release: inventory.release?.version,
      bootRev: inventory.bootRev,
      packages: {
        for (final p in inventory.packages.values)
          p.name: PluginClientInfo(
            package: p.name,
            hasClient: p.hasClient,
            rev: p.rev,
            official: p.official,
            enabled: p.enabled,
            installed: p.installed,
            version: p.version,
            rowIds: p.rowIds,
            configNamespaces: [
              if (namespaces != null)
                for (final row in p.rowIds)
                  if (namespaces[row] case final view? when isPluginForm(view)) row,
            ],
            fallbackNamespaces: [
              if (namespaces != null)
                for (final row in p.rowIds)
                  if (namespaces[row] case final view? when !isPluginForm(view) && schemaSections(view).isNotEmpty) row,
            ],
            panels: p.panels,
            pet: p.pet,
          ),
      },
      occupancy: inventory.slots?.map(
        (slot, list) => MapEntry(slot, [
          for (final o in list)
            SlotOccupant(
              slot: slot,
              package: o.package,
              cell: o.cell,
              order: o.order,
              label: o.label?.resolve(locale),
              official: o.official,
            ),
        ]),
      ),
      occupancyStale: inventory.occupancyStale,
      routeGuard: inventory.routeGuard,
      webReachable: webReachable,
      nativePanels: nativePanels,
    );
  }

  final ClientInventoryTier tier;

  final String? release;
  final String? bootRev;
  final Map<String, PluginClientInfo> packages;

  final Map<String, List<SlotOccupant>>? occupancy;

  final bool occupancyStale;

  final bool routeGuard;

  final bool webReachable;

  final List<NativePanel> nativePanels;

  NativePanel? nativePanel(String package, String cell) {
    final id = nativePanelId(cell);
    if (id == null) return null;
    return nativePanels.where((p) => p.package == package && p.id == id).firstOrNull;
  }

  bool get needsProbe => tier == ClientInventoryTier.bridge && occupancyStale;

  PluginClientInfo infoOf(String package) => packages[package] ?? PluginClientInfo.assumed(package);

  bool isOfficial(String package) => packages[package]?.official ?? isOfficialPackageName(package);

  List<SlotOccupant> occupantsFor(String slot, {String? package, String? cell}) {
    final reported = occupancy?[slot] ?? const <SlotOccupant>[];
    final guessed = occupancy == null || occupancyStale ? _inferred(slot) : const <SlotOccupant>[];
    final seen = <(String, String)>{};
    return [
      for (final o in [..._native(slot), ...reported, ...guessed])
        if ((package == null || o.package == package) &&
            (cell == null || o.cell == cell) &&
            seen.add((o.package, o.cell)))
          o,
    ];
  }

  List<SlotOccupant> _native(String slot) {
    if (nativePanels.isEmpty) return const [];
    final placement = switch (slot) {
      Slots.rightPaneTab => DshGoPanel.sessionTab,
      Slots.main => DshGoPanel.features,
      Slots.dshGoPanel => '',
      _ => null,
    };
    if (placement == null) return const [];
    return [
      for (final p in nativePanels)
        if (placement.isEmpty || p.placement.contains(placement))
          SlotOccupant(slot: slot, package: p.package, cell: '$nativeCellPrefix${p.id}', label: p.title),
    ];
  }

  List<SlotOccupant> _inferred(String slot) {
    final inference = seatPolicyOf(slot).inference;
    if (inference == SlotInference.none) return const [];
    return [
      for (final p in packages.values)
        if (p.hasClient && p.installed && !p.official)
          ...switch (inference) {
            SlotInference.bundleConfig => [
              SlotOccupant(slot: slot, package: p.package, cell: p.package, inferred: true),
            ],
            SlotInference.rowConfig => [
              for (final row in p.rowIds)
                SlotOccupant(slot: slot, package: p.package, cell: '${p.package}#$row', inferred: true),
            ],
            SlotInference.none => const <SlotOccupant>[],
          },
    ];
  }
}
