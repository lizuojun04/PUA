import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/android_features.dart';
import '../../../state/app_icon_state.dart';
import '../../common/pressable.dart';
import '../../shell/brand_glyph.g.dart';
import '../../theme/theme.dart';
import '../../common/brief_notice.dart';

class AppIconPicker extends ConsumerWidget {
  const AppIconPicker({super.key, this.padding = const EdgeInsets.all(16)});

  final EdgeInsetsGeometry padding;

  static const gap = 12.0;

  static const ring = 2.0;
  static const ringGap = 3.0;

  static const maxIcon = 56.0;

  static const labelGap = 8.0;

  static double iconFor(double width) => math.min(maxIcon, width - 2 * (ring + ringGap));

  static double extent(double icon) => icon + 2 * (ring + ringGap);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appIconProvider).value;
    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final column = (constraints.maxWidth - gap * (AppIcon.values.length - 1)) / AppIcon.values.length;
          final icon = iconFor(column);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, choice) in AppIcon.values.indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                Expanded(
                  child: _Option(
                    icon: choice,
                    size: icon,
                    mask: state?.mask,
                    selected: state?.current == choice,
                    onTap: state == null || state.current == choice
                        ? null
                        : () => unawaited(_select(context, ref, choice)),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _select(BuildContext context, WidgetRef ref, AppIcon icon) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = ref.read(operatingSystemProvider) == 'ohos'
        ? l10n.harmonyIconChangeFailed
        : l10n.pluginsIconChangeFailed;
    final ok = await ref.read(appIconProvider.notifier).select(icon);
    if (ok) {
      messenger?.showBriefNotice(wordsForIos ? l10n.iosIconChanged : l10n.pluginsIconChanged);
    } else {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failed)));
    }
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.icon,
    required this.size,
    required this.mask,
    required this.selected,
    required this.onTap,
  });

  final AppIcon icon;
  final double size;
  final List<double>? mask;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = AppMotion.of(context, AppMotion.quick);
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Pressable(
        onTap: onTap ?? () {},
        haptic: onTap != null,
        semanticLabel: icon.label,
        child: Column(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(end: selected ? 1 : 0),
              duration: duration,
              curve: AppMotion.std,
              builder: (context, t, child) => CustomPaint(
                key: ValueKey('app-icon-${icon.name}'),
                painter: _RingPainter(
                  mask: mask,
                  icon: size,
                  color: scheme.primary.withValues(alpha: t),
                ),
                child: child,
              ),
              child: SizedBox.square(
                dimension: AppIconPicker.extent(size),
                child: Center(
                  child: AppIconPreview(icon, size: size, mask: mask),
                ),
              ),
            ),
            const SizedBox(height: AppIconPicker.labelGap),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: theme.textTheme.labelMedium!.copyWith(
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              child: Text(icon.label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.mask, required this.icon, required this.color});

  final List<double>? mask;
  final double icon;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    final side = icon + 2 * AppIconPicker.ringGap + AppIconPicker.ring;
    final inset = (size.width - side) / 2;
    canvas.drawPath(
      launcherMaskPath(mask, side).shift(Offset(inset, (size.height - side) / 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = AppIconPicker.ring
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.icon != icon || old.mask != mask;
}

class AppIconArt {
  const AppIconArt._(this.from, this.to, this.glyph, [this.mono]);

  final Color from;
  final Color to;
  final AppIconGlyph glyph;

  final Color? mono;

  static const start = Offset(7.57, -5.87);
  static const end = Offset(100.43, 113.87);

  static AppIconArt of(AppIcon icon) => switch (icon) {
    AppIcon.mist => const AppIconArt._(Color(0xFF9AB0E8), Color(0xFF405AAD), AppIconGlyph.glassDark),
    AppIcon.night => const AppIconArt._(Color(0xFF2C3D6C), Color(0xFF0C122D), AppIconGlyph.glassDark),
    AppIcon.frost => const AppIconArt._(Color(0xFFFCFDFF), Color(0xFFDDE5F8), AppIconGlyph.glassLight),
    AppIcon.ink => const AppIconArt._(Color(0xFF292B30), Color(0xFF0D0E11), AppIconGlyph.mono, Color(0xFFF5F7FB)),
  };
}

enum AppIconGlyph { glassDark, glassLight, mono }

class AppIconPreview extends StatelessWidget {
  const AppIconPreview(this.icon, {super.key, this.size = AppIconPicker.maxIcon, this.mask});

  final AppIcon icon;
  final double size;
  final List<double>? mask;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _IconPainter(icon, mask, Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08)),
  );
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.icon, this.mask, this.edge);

  final AppIcon icon;
  final List<double>? mask;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final art = AppIconArt.of(icon);
    final clip = launcherMaskPath(mask, size.width);
    canvas
      ..save()
      ..clipPath(clip)
      ..save()
      ..scale(size.width / 72)
      ..translate(-18, -18)
      ..drawRect(
        const Rect.fromLTWH(0, 0, 108, 108),
        Paint()..shader = ui.Gradient.linear(AppIconArt.start, AppIconArt.end, [art.from, art.to]),
      );
    switch (art.glyph) {
      case AppIconGlyph.mono:
        final paint = Paint()..color = art.mono!;
        canvas
          ..drawPath(BrandGlyph.body, paint)
          ..drawPath(BrandGlyph.bubble, paint);
      case AppIconGlyph.glassDark || AppIconGlyph.glassLight:
        final dark = art.glyph == AppIconGlyph.glassDark;
        canvas
          ..drawPath(BrandGlyph.body, Paint()..shader = dark ? BrandGlyph.tailDark : BrandGlyph.tailLight)
          ..drawPath(BrandGlyph.fin, Paint()..shader = dark ? BrandGlyph.finDark : BrandGlyph.finLight)
          ..drawPath(BrandGlyph.belly, Paint()..shader = dark ? BrandGlyph.bellyDark : BrandGlyph.bellyLight)
          ..drawPath(BrandGlyph.bubble, Paint()..shader = dark ? BrandGlyph.bubbleDark : BrandGlyph.bubbleLight);
    }
    canvas
      ..restore()
      ..drawPath(
        clip,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = edge,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.icon != icon || old.mask != mask || old.edge != edge;
}

Path launcherMaskPath(List<double>? mask, double side) {
  if (mask == null || mask.length < 6) {
    return RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(side * 0.32))
        .getOuterPath(Rect.fromLTWH(0, 0, side, side));
  }
  final path = Path()..moveTo(mask[0] * side, mask[1] * side);
  for (var i = 2; i + 1 < mask.length; i += 2) {
    path.lineTo(mask[i] * side, mask[i + 1] * side);
  }
  return path..close();
}
