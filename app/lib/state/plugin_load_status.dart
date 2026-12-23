import 'package:dsh_client/dsh_client.dart';

import 'engine_settings_state.dart' show InventoryStatus, inventoryStatus;

class BundleRowLoad {
  const BundleRowLoad(this.row, this.entry);

  final PluginBundleRow row;
  final PluginInventoryEntry? entry;

  InventoryStatus? get status =>
      entry == null ? null : inventoryStatus(enabled: entry!.enabled, fiberPhase: entry!.fiberPhase);

  List<String> get metadataErrors => {
    for (final error in [row.meta?.error, entry?.meta?.error])
      if (error != null && error.trim().isNotEmpty) error.trim(),
  }.toList(growable: false);

  bool get incomplete => status != InventoryStatus.running && status != InventoryStatus.off;
  bool get hasIssue => incomplete || metadataErrors.isNotEmpty;
}

List<BundleRowLoad> bundleLoadRows(PluginBundle bundle, PluginInventory inventory) {
  if (!bundle.enabled) return const [];
  final entries = <String, List<PluginInventoryEntry>>{};
  for (final entry in inventory.entries) {
    (entries[entry.entryId] ??= []).add(entry);
  }
  return [
    for (final row in bundle.rows)
      BundleRowLoad(row, row.entryId == null || row.entryId!.isEmpty ? null : entries[row.entryId]?.singleOrNull),
  ];
}
