import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/seams/seams.dart';
import '../../../state/sessions_state.dart';
import '../../common/list_page_row.dart';
import '../../theme/app_icons.dart';
import '../../web/web_target.dart';
import 'seat_links.dart' show seatWebOpenerProvider;

enum WebPlace {
  besideComposer,
  header,
  messages,
  overlay,
  sidebar,
  rightbar,
  files,
  settings,
  plugins,
  newChat,
  elsewhere,

  unknown;

  String get label => switch (this) {
    besideComposer => appL10n.plugslotsPlaceBesideComposer,
    header => appL10n.plugslotsPlaceHeader,
    messages => appL10n.plugslotsPlaceMessages,
    overlay => appL10n.plugslotsPlaceOverlay,
    sidebar => appL10n.plugslotsPlaceSidebar,
    rightbar => appL10n.plugslotsPlaceRightbar,
    files => appL10n.plugslotsPlaceFiles,
    settings => appL10n.plugslotsPlaceSettings,
    plugins => appL10n.plugslotsPlacePlugins,
    newChat => appL10n.plugslotsPlaceNewChat,
    elsewhere => appL10n.plugslotsPlaceElsewhere,
    unknown => appL10n.plugslotsPlaceUnknown,
  };

  static WebPlace of(String slot) {
    if (slot.startsWith('conversation.input.') || slot.startsWith('conversation.composer')) return besideComposer;
    if (slot.startsWith('conversation.session.header') || slot == 'conversation.header.leading') return header;
    if (slot.startsWith('conversation.chat.') ||
        slot == 'conversation.user.text.node' ||
        slot.startsWith('tool.call.') ||
        slot == 'conversation.plan-review.actions') {
      return messages;
    }
    if (slot.startsWith('shell.')) return overlay;
    if (slot.startsWith('sidebar.right.tab.document') || slot.startsWith('deliverables.')) return files;
    if (slot.startsWith('sidebar.right.')) return rightbar;
    if (slot.startsWith('sidebar')) return sidebar;
    if (slot.startsWith('settings')) return settings;
    if (slot.startsWith('plugins.')) return plugins;
    if (slot.startsWith('conversation.hero.')) return newChat;
    return elsewhere;
  }

  DshWebTarget target({String? sessionId, List<String> pluginNames = const []}) => switch (this) {
    besideComposer || header || messages || rightbar || files => DshWebTarget(sessionId: sessionId),
    sidebar => const DshWebTarget(sidebar: true),
    settings => const DshWebTarget(settings: DshWebSettings.general),
    plugins => DshWebTarget(pluginItem: pluginNames),
    newChat => const DshWebTarget(newSession: true),
    overlay || elsewhere || unknown => const DshWebTarget(),
  };
}

List<WebPlace> pluginWebPlaces(
  SeatInventory inventory,
  String package, {
  bool overlaySeated = false,
}) {
  if (!inventory.webReachable) return const [];
  final info = inventory.infoOf(package);
  if (!info.hasClient || info.official || !info.enabled) return const [];
  final occupancy = inventory.occupancy;
  if (occupancy == null || inventory.occupancyStale) return const [WebPlace.unknown];
  final places = <WebPlace>{
    for (final MapEntry(key: slot, value: occupants) in occupancy.entries)
      if (!Slots.seated.contains(slot) &&
          !(overlaySeated && slot == Slots.shellOverlay) &&
          occupants.any((o) => o.package == package && !o.official))
        WebPlace.of(slot),
  };
  return [
    for (final place in WebPlace.values)
      if (places.contains(place)) place,
  ];
}

class PluginWebPlacesSection extends ConsumerWidget {
  const PluginWebPlacesSection({super.key, required this.package, this.pluginNames = const []});

  final String package;

  final List<String> pluginNames;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inventory = ref.watch(seatInventoryProvider);
    if (inventory == null) return const SizedBox.shrink();
    const overlayRequest = SeatRequest(slot: Slots.shellOverlay, placement: SeatPlacement.overlay);
    final overlaySeated =
        ref.watch(seatRenderersProvider).island != null &&
        ref
            .watch(seatPlanProvider(overlayRequest))
            .items
            .any((i) => i.mode == SeatMode.island && i.occupant.package == package);
    final places = pluginWebPlaces(inventory, package, overlaySeated: overlaySeated);
    if (places.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: ListPageCard(
        key: const ValueKey('plugin-web-places'),
        title: l10n.plugslotsWebPlacesTitle,
        margin: EdgeInsets.zero,
        children: [
          for (final place in places)
            ListPageRow(
              key: ValueKey('web-place-${place.name}'),
              icon: AppIcons.webApp,
              title: place.label,
              meta: l10n.commonWeb,
              chevron: true,
              onTap: () => ref.read(seatWebOpenerProvider)(
                context,
                ref,
                place.target(sessionId: ref.read(currentSessionProvider), pluginNames: [...pluginNames, package]),
              ),
            ),
        ],
      ),
    );
  }
}
