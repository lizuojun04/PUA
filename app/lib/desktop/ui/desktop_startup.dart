import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../launch/whale_motion.dart';
import '../../ui/launch/whale_painter.dart';
import '../../ui/shell/brand_mark.dart';
import '../../ui/theme/theme.dart';

/// Plays only while the initial page is unknown. Readiness never waits for a
/// full animation or for a response from the local agent host.
class DesktopStartup extends StatefulWidget {
  const DesktopStartup({super.key});

  @override
  State<DesktopStartup> createState() => _DesktopStartupState();
}

class _DesktopStartupState extends State<DesktopStartup> {
  bool _skipped = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppBackdrop(
      child: _skipped || AppMotion.reduced(context)
          ? const Center(child: BrandMark(size: 64, tile: true))
          : Semantics(
              button: true,
              label: context.l10n.desktopSkip,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _skipped = true),
                child: RepaintBoundary(child: _LaunchWhale(key: ValueKey(theme.brightness))),
              ),
            ),
    );
  }
}

class _LaunchWhale extends StatefulWidget {
  const _LaunchWhale({super.key});

  @override
  State<_LaunchWhale> createState() => _LaunchWhaleState();
}

class _LaunchWhaleState extends State<_LaunchWhale> with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this, duration: AppMotion.of(context, WhaleMotion.total))
    ..forward();
  late final _scene = WhaleScene(
    dark: Theme.of(context).brightness == Brightness.dark,
    text: Theme.of(context).textTheme.bodyMedium,
  );

  @override
  Widget build(BuildContext context) {
    final scene = _scene;
    final progress = _progress;
    return LayoutBuilder(
      builder: (context, box) => CustomPaint(
        size: box.biggest,
        painter: WhalePainter(
          scene: scene,
          cover: Rect.fromCenter(
            center: box.biggest.center(Offset.zero),
            width: WhaleMotion.icon,
            height: WhaleMotion.icon,
          ),
          progress: progress,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _progress.dispose();
    _scene.dispose();
    super.dispose();
  }
}
