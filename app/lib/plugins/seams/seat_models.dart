import 'package:flutter/foundation.dart';

import '../../state/hosts_state.dart' show HostRef;
import 'slot_catalog.dart';

export 'slot_catalog.dart' show IslandForm;

@immutable
class SlotOccupant {
  const SlotOccupant({
    required this.slot,
    required this.package,
    this.cell = '',
    this.order = 0,
    this.label,
    this.official = false,
    this.inferred = false,
  });

  final String slot;

  final String package;

  final String cell;
  final int order;

  final String? label;

  final bool official;

  final bool inferred;

  @override
  bool operator ==(Object other) =>
      other is SlotOccupant &&
      other.slot == slot &&
      other.package == package &&
      other.cell == cell &&
      other.order == order &&
      other.label == label &&
      other.official == official &&
      other.inferred == inferred;

  @override
  int get hashCode => Object.hash(slot, package, cell, order, label, official, inferred);

  @override
  String toString() => 'SlotOccupant($slot, $package, cell: $cell${inferred ? ', inferred' : ''})';
}

enum SeatPlacement {
  page,

  panel,

  overlay,

  row;

  IslandForm? get islandForm => switch (this) {
    page => IslandForm.page,
    panel => IslandForm.panel,
    overlay => IslandForm.overlay,
    row => null,
  };
}

@immutable
class SeatContext {
  const SeatContext({required this.host, this.sessionId, required this.placement, this.webAvailable = true});

  final HostRef host;

  final String? sessionId;
  final SeatPlacement placement;

  final bool webAvailable;

  @override
  bool operator ==(Object other) =>
      other is SeatContext &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.placement == placement &&
      other.webAvailable == webAvailable;

  @override
  int get hashCode => Object.hash(host, sessionId, placement, webAvailable);
}

@immutable
class PluginClientInfo {
  const PluginClientInfo({
    required this.package,
    this.hasClient = false,
    this.rev,
    this.official = false,
    this.enabled = false,
    this.installed = false,
    this.version,
    this.rowIds = const [],
    this.configNamespaces = const [],
    this.fallbackNamespaces = const [],
    this.panels = const [],
    this.pet,
  });

  const PluginClientInfo.assumed(this.package)
    : hasClient = true,
      rev = null,
      official = false,
      enabled = true,
      installed = false,
      version = null,
      rowIds = const [],
      configNamespaces = const [],
      fallbackNamespaces = const [],
      panels = const [],
      pet = null;

  final String package;

  final bool hasClient;

  final String? rev;
  final bool official;
  final bool enabled;

  final bool installed;
  final String? version;

  final List<String> rowIds;

  final List<String> configNamespaces;

  final List<String> fallbackNamespaces;

  final List<String> panels;

  final String? pet;
}

@immutable
class IslandSpec {
  const IslandSpec({
    required this.host,
    required this.form,
    required this.slot,
    this.cell,
    this.package,
    this.sessionId,
    this.maskOfficial = false,
  });

  final HostRef host;
  final IslandForm form;
  final String slot;

  final String? cell;

  final String? package;
  final String? sessionId;

  final bool maskOfficial;

  String get key => [
    host.kind.name,
    host.id,
    form.name,
    slot,
    package != null && package != cell ? '$package:${cell ?? ''}' : (cell ?? ''),
    sessionId ?? '',
  ].join('|');

  @override
  bool operator ==(Object other) =>
      other is IslandSpec &&
      other.host == host &&
      other.form == form &&
      other.slot == slot &&
      other.cell == cell &&
      other.package == package &&
      other.sessionId == sessionId &&
      other.maskOfficial == maskOfficial;

  @override
  int get hashCode => Object.hash(host, form, slot, cell, package, sessionId, maskOfficial);

  @override
  String toString() => 'IslandSpec($key)';
}

abstract interface class IslandBudget {
  bool canOpen(IslandSpec spec);
}

class NoIslandBudget implements IslandBudget {
  const NoIslandBudget();

  @override
  bool canOpen(IslandSpec spec) => false;
}

class OpenIslandBudget implements IslandBudget {
  const OpenIslandBudget();

  @override
  bool canOpen(IslandSpec spec) => true;
}

enum SeatOverride {
  native,
  island,
  web,
  hidden;

  static SeatOverride? tryParse(Object? value) => switch (value) {
    'native' => native,
    'island' => island,
    'web' => web,
    'hidden' => hidden,
    _ => null,
  };
}

@immutable
class SeatOverrides {
  const SeatOverrides([this.bySlot = const {}]);

  static const none = SeatOverrides();

  final Map<String, Map<String, SeatOverride>> bySlot;

  SeatOverride? lookup(String slot, String package) => bySlot[slot]?[package];

  bool get isEmpty => bySlot.values.every((m) => m.isEmpty);

  @override
  bool operator ==(Object other) => other is SeatOverrides && mapEquals(_flat, other._flat);

  @override
  int get hashCode => Object.hashAllUnordered(_flat.entries.map((e) => Object.hash(e.key, e.value)));

  Map<String, SeatOverride> get _flat => {
    for (final MapEntry(key: slot, value: packages) in bySlot.entries)
      for (final MapEntry(key: package, value: value) in packages.entries) '$slot\u0000$package': value,
  };
}
