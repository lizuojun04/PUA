import 'package:dsh_client/dsh_client.dart' show CordisPlugin;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/seams/seams.dart';
import '../../theme/theme.dart';

class CordisIslandSeat extends ConsumerStatefulWidget {
  const CordisIslandSeat({super.key, required this.plugin});

  final CordisPlugin plugin;

  static const minHeight = 240.0;
  static const maxHeight = 360.0;

  static const gap = 20.0;

  @override
  ConsumerState<CordisIslandSeat> createState() => _CordisIslandSeatState();
}

class _CordisIslandSeatState extends ConsumerState<CordisIslandSeat> {
  IslandSpec? _fallen;

  @override
  Widget build(BuildContext context) {
    final plugin = widget.plugin;
    final plan = ref.watch(
      seatPlanProvider(SeatRequest(slot: Slots.cordisView, placement: SeatPlacement.page, sessionId: plugin.agentId)),
    );
    final item = plan.visible
        .where((i) => i.mode == SeatMode.island && CordisAdapter.matches(plugin, i.occupant))
        .firstOrNull;
    final spec = item?.island;
    if (item == null || spec == null || spec == _fallen) return const SizedBox.shrink();

    Widget fallback(BuildContext context) {
      if (_fallen != spec) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _fallen = spec);
        });
      }
      return const SizedBox.shrink();
    }

    final island = ref.watch(seatRenderersProvider).island;
    final height = (MediaQuery.sizeOf(context).height * 0.4).clamp(
      CordisIslandSeat.minHeight,
      CordisIslandSeat.maxHeight,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: CordisIslandSeat.gap),
      child: SizedBox(
        height: height,
        child: GlassSurface(
          tier: GlassTier.card,
          borderRadius: AppShape.radiusLg,
          child: ClipRSuperellipse(
            borderRadius: AppShape.radiusLg,
            child: Builder(builder: (context) => island?.call(context, spec, [item], fallback) ?? fallback(context)),
          ),
        ),
      ),
    );
  }
}
