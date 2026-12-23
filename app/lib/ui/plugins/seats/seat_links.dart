import 'package:dsh_client/dsh_client.dart' show PluginBundle;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/seams/seams.dart';
import '../../../state/plugins_state.dart';
import '../../common/empty_view.dart';
import '../../common/list_page_row.dart';
import '../../engine_settings/engine_settings_page.dart' show namespaceTitle;
import '../../engine_settings/schema_form.dart' show SchemaUnsupportedField;
import '../../theme/app_icons.dart';
import '../../web/dsh_web_launcher.dart';
import '../../web/web_target.dart';
import 'plugin_seat_page.dart';
import 'seat_island.dart' show seatIslandLabels;

final seatWebOpenerProvider = Provider<void Function(BuildContext context, WidgetRef ref, DshWebTarget target)>(
  (ref) =>
      (context, ref, target) => openDshWeb(context, ref, target: target),
);

PluginBundle? seatBundleOf(List<PluginBundle>? bundles, String package) =>
    bundles?.where((b) => b.name == package).firstOrNull;

String seatOccupantTitle(SlotOccupant o, {PluginBundle? bundle}) {
  final label = o.label?.trim();
  if (label != null && label.isNotEmpty) return label;
  return bundle?.title() ?? o.package;
}

String seatEntryTitle(SlotOccupant o, {SeatInventory? inventory, PluginBundle? bundle}) {
  final label = o.label?.trim();
  if (label != null && label.isNotEmpty) return label;
  final named = switch (o.slot) {
    Slots.main => Slots.panelList,
    Slots.rightPaneTab => Slots.rightPaneTabTitle,
    _ => null,
  };
  if (named != null && inventory != null) {
    final entries = [
      for (final e in inventory.occupantsFor(named, package: o.package))
        if (e.label?.trim().isNotEmpty ?? false) e,
    ];
    final entry = entries.where((e) => e.cell == o.cell).firstOrNull ?? (entries.length == 1 ? entries.single : null);
    if (entry != null) return entry.label!.trim();
  }
  return seatOccupantTitle(o, bundle: bundle);
}

String seatConfigTitle(SlotOccupant o, {PluginBundle? bundle}) {
  if (o.slot != Slots.rowConfig) return appL10n.commonSettings;
  final row = o.cell.substring(o.cell.lastIndexOf('#') + 1);
  return bundle?.rows.where((r) => r.rowId == row).firstOrNull?.meta?.title?.resolve() ?? appL10n.commonSettings;
}

DshWebTarget seatWebTarget(SlotOccupant o, {String? sessionId, PluginBundle? bundle, List<String> labels = const []}) {
  switch (o.slot) {
    case Slots.settingsSection:
      if (o.cell.isEmpty) return const DshWebTarget(settings: DshWebSettings.general);
      return DshWebTarget(settingsSection: o.cell, settingsPackage: o.package, settingsLabels: [?o.label, ...labels]);
    case Slots.generalItem:
      return const DshWebTarget(settings: DshWebSettings.general);
    case Slots.settingsPluginsTab:
      return const DshWebTarget(settingsSection: 'plugins');
    case Slots.sidebarFooter:
      return const DshWebTarget(sidebar: true);
    case Slots.bundleConfig || Slots.rowConfig || Slots.pluginDetailSection:
      return DshWebTarget(pluginItem: [...?bundle?.meta?.title?.all, o.package]);
    case Slots.main || Slots.panelList:
      final panel = DshWebPanel.values.where((p) => p.key == o.cell).firstOrNull;
      return panel == null ? const DshWebTarget(sidebar: true) : DshWebTarget(panel: panel);
    case Slots.cordisView:
      return DshWebTarget(sessionId: sessionId, panel: DshWebPanel.cordis);
  }
  return DshWebTarget(sessionId: sessionId);
}

@immutable
class SeatRowEntry {
  const SeatRowEntry({required this.web, required this.open});

  final bool web;
  final void Function(BuildContext context) open;
}

SeatRowEntry seatRowEntry(WidgetRef ref, SeatContext seat, SeatItem item, {required String title}) {
  final o = item.occupant;
  final page = SeatRequest(
    slot: o.slot,
    placement: SeatPlacement.page,
    sessionId: seat.sessionId,
    package: o.package,
    cell: o.cell,
  );
  final paged = ref
      .watch(seatPlanProvider(page))
      .visible
      .any((i) => i.mode == SeatMode.island || i.mode == SeatMode.native);
  if (paged) {
    return SeatRowEntry(
      web: false,
      open: (context) => Navigator.of(context).push(PluginSeatPage.route(title: title, request: page)),
    );
  }
  final bundle = seatBundleOf(ref.watch(installedPluginsProvider.select((s) => s.value)), o.package);
  final target = seatWebTarget(
    o,
    sessionId: seat.sessionId,
    bundle: bundle,
    labels: seatIslandLabels([item], ref.watch(bridgeInventoryProvider.select((s) => s.value))),
  );
  return SeatRowEntry(web: true, open: (context) => ref.read(seatWebOpenerProvider)(context, ref, target));
}

class SeatWebLink extends ConsumerWidget {
  const SeatWebLink({super.key, required this.seat, required this.item});

  final SeatContext seat;
  final SeatItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final o = item.occupant;
    final bundle = seatBundleOf(ref.watch(installedPluginsProvider.select((s) => s.value)), o.package);
    if (item.configNamespace case final ns?) {
      final title =
          bundle?.rows.where((row) => row.rowId == ns).firstOrNull?.meta?.title?.resolve() ?? namespaceTitle(ns);
      return SchemaUnsupportedField(title: title, ns: ns);
    }
    final name = seatEntryTitle(o, inventory: ref.watch(seatInventoryProvider), bundle: bundle);
    if (seat.placement == SeatPlacement.page || seat.placement == SeatPlacement.overlay) {
      final target = seatWebTarget(
        o,
        sessionId: seat.sessionId,
        bundle: bundle,
        labels: seatIslandLabels([item], ref.watch(bridgeInventoryProvider.select((s) => s.value))),
      );
      return Align(
        alignment: const Alignment(0, -0.5),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: EmptyView(
            icon: AppIcons.webApp,
            title: name,
            actionLabel: l10n.commonOpenInWeb,
            onAction: () => ref.read(seatWebOpenerProvider)(context, ref, target),
          ),
        ),
      );
    }
    final config = o.slot == Slots.bundleConfig || o.slot == Slots.rowConfig;
    final entry = seatRowEntry(ref, seat, item, title: config ? (bundle?.title() ?? name) : name);
    return ListPageRow(
      icon: config ? AppIcons.configure : AppIcons.plugin,
      title: config ? seatConfigTitle(o, bundle: bundle) : name,
      meta: entry.web ? l10n.commonWeb : null,
      chevron: true,
      onTap: () => entry.open(context),
    );
  }
}
