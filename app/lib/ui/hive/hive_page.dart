import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../../state/settings_state.dart';
import '../chat/agent/agent_mark.dart';
import '../theme/app_icons.dart';
import 'hive_layout.dart';

class HivePage extends ConsumerWidget {
  const HivePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(hiveProvider), l = context.l10n;
    final across = ref.watch(settingsProvider.select((s) => s.hiveAcross));
    final colors = Theme.of(context).colorScheme;
    final devices = model.devices;
    final groups = [for (var i = 0; i < devices.length; i++) model.cells.values.where((c) => c.device == i).toList()];
    Color tint(HiveCell c) => c.waiting
        ? colors.tertiary
        : c.busy
        ? colors.primary
        : colors.onSurfaceVariant;
    String status(HiveCell c) => c.waiting
        ? l.hiveWaitsForYou
        : c.busy
        ? l.hiveBusy
        : l.hiveIdle;
    final list = ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        Text(
          l.hiveCounts(devices.length, model.cells.length, model.busy),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final (i, device) in devices.indexed) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Icon(device.mobile ? AppIcons.thisPhone : AppIcons.computer, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(device.name, style: Theme.of(context).textTheme.titleMedium)),
            ],
          ),
          const Divider(),
          if (groups[i].isEmpty) Text(l.hiveConnected),
          for (final c in groups[i])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: AgentMark(id: c.agent, label: c.name),
              title: Text(c.name),
              trailing: Text(
                status(c),
                style: TextStyle(color: tint(c), fontWeight: FontWeight.w600),
              ),
            ),
        ],
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(l.hiveAcross),
          subtitle: Text(l.hiveAcrossAbout),
          value: across,
          onChanged: ref.read(settingsProvider.notifier).setHiveAcross,
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(title: Text(l.hiveTitle)),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (devices.isEmpty) return list;
            final wide = constraints.maxWidth >= 800;
            final size = Size(
              wide ? constraints.maxWidth - 320 : constraints.maxWidth,
              wide ? constraints.maxHeight : constraints.maxHeight * .42,
            );
            if (size.height < 160 || size.width < 240) return list;
            final layout = HiveLayout.of(
              size,
              [
                for (final (i, cells) in groups.indexed)
                  if (cells.isEmpty) ['empty-$i'] else [for (final c in cells) c.id],
              ],
              [for (var i = 1; i < devices.length; i++) (0, i)],
              largest: 42,
              across: 11,
            );
            final map = SizedBox.fromSize(
              size: size,
              child: Stack(
                children: [
                  Positioned.fill(child: CustomPaint(painter: _Grid(layout, colors))),
                  for (final c in model.cells.values)
                    if (layout.cells[c.id] case final point?)
                      Positioned.fromRect(
                        rect: Rect.fromCircle(center: point, radius: layout.radius * .78),
                        child: Tooltip(
                          message: '${devices[c.device].name} · ${c.name} · ${status(c)}',
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: _Cell(tint(c)),
                              color: tint(c).withValues(alpha: c.busy || c.waiting ? .25 : .08),
                            ),
                            child: Center(
                              child: AgentMark(id: c.agent, label: c.name, size: layout.radius * .85),
                            ),
                          ),
                        ),
                      ),
                  for (final (index, point) in layout.names.indexed)
                    Positioned(
                      left: (point.dx - 64).clamp(0, size.width - 128),
                      top: (point.dy - 10).clamp(0, size.height - 26),
                      width: 128,
                      child: Text(
                        devices[index].name,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            );
            return wide
                ? Row(
                    children: [
                      Expanded(child: map),
                      const VerticalDivider(width: 1),
                      SizedBox(width: 319, child: list),
                    ],
                  )
                : Column(
                    children: [
                      map,
                      Expanded(child: list),
                    ],
                  );
          },
        ),
      ),
    );
  }
}

class _Cell extends OutlinedBorder {
  _Cell(Color color) : super(side: BorderSide(color: color));
  @override
  _Cell copyWith({BorderSide? side}) => _Cell((side ?? this.side).color);
  @override
  _Cell scale(double t) => this;
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => hiveHexagon(rect.center, rect.shortestSide / 2);
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect.deflate(1));
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      canvas.drawPath(getOuterPath(rect), side.toPaint());
}

class _Grid extends CustomPainter {
  _Grid(this.layout, this.colors);
  final HiveLayout layout;
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.outlineVariant.withValues(alpha: .24);
    for (final ghost in layout.ghosts) {
      canvas.drawPath(hiveHexagon(ghost.at, layout.radius * .84), pen);
    }
    pen.color = colors.primary.withValues(alpha: .42);
    for (final link in layout.links) {
      canvas.drawPath(link.whole, pen);
    }
  }

  @override
  bool shouldRepaint(_Grid oldDelegate) => oldDelegate.layout != layout || oldDelegate.colors != colors;
}
