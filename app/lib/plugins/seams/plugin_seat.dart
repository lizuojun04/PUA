import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'seat_models.dart';
import 'seat_planner.dart';
import 'seat_state.dart';

class PluginSeat extends ConsumerWidget {
  const PluginSeat({
    super.key,
    required this.slot,
    this.sessionId,
    required this.placement,
    this.package,
    this.cell,
    this.layout,
  });

  final String slot;

  final String? sessionId;
  final SeatPlacement placement;

  final String? package;

  final String? cell;

  final Widget Function(BuildContext context, List<Widget> children)? layout;

  SeatRequest get request =>
      SeatRequest(slot: slot, placement: placement, sessionId: sessionId, package: package, cell: cell);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(seatPlanProvider(request));
    final items = plan.visible;
    if (items.isEmpty) return const SizedBox.shrink();
    final renderers = ref.watch(seatRenderersProvider);

    Widget webLink(BuildContext context, SeatItem item) =>
        renderers.webLink?.call(context, plan.seat, item) ?? const SizedBox.shrink();

    final islands = <IslandSpec, List<SeatItem>>{};
    for (final item in items) {
      if (item.island case final spec?) (islands[spec] ??= []).add(item);
    }

    final children = <Widget>[];
    for (final item in items) {
      final key = ValueKey([
        item.mode.name, item.occupant.package, item.occupant.cell, ?item.configNamespace,
      ].join('|'));
      switch (item.mode) {
        case SeatMode.native:
          children.add(KeyedSubtree(key: key, child: item.adapter!.build(context, plan.seat, item.occupant)));
        case SeatMode.island:
          final group = islands[item.island!]!;
          if (!identical(group.first, item)) continue;
          Widget fallback(BuildContext context) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final i in group) webLink(context, i)],
          );
          children.add(
            KeyedSubtree(
              key: ValueKey('island|${item.island!.key}'),
              child: Builder(
                builder: (context) =>
                    renderers.island?.call(context, item.island!, group, fallback) ?? fallback(context),
              ),
            ),
          );
        case SeatMode.webLink:
          children.add(
            KeyedSubtree(
              key: key,
              child: Builder(builder: (context) => webLink(context, item)),
            ),
          );
        case SeatMode.hidden:
          break;
      }
    }
    return layout?.call(context, children) ??
        Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}
