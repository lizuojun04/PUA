import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../theme/theme.dart';
import 'pressable.dart';
import 'status_dot.dart';
import 'smooth_size.dart';

export 'status_dot.dart' show StatusTone, StatusDot;

class AnimatedStatusDot extends StatelessWidget {
  const AnimatedStatusDot({super.key, required this.tone, this.size = 8});

  final StatusTone tone;
  final double size;

  @override
  Widget build(BuildContext context) => StatusDot(tone: tone, size: size, animateColor: true);
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.tone, required this.label, this.onTap});

  final StatusTone tone;
  final String label;

  final VoidCallback? onTap;

  static const height = 24.0;

  static const padding = 10.0;

  static (Color, Color) colorsFor(BuildContext context, StatusTone tone) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final dot = StatusDot.colorFor(context, tone);
    return switch (tone) {
      StatusTone.idle => (
        dark ? Colors.white.withValues(alpha: 0.08) : theme.colorScheme.onSurface.withValues(alpha: 0.06),
        colors.textTertiary,
      ),
      StatusTone.ok => (dot.withValues(alpha: dark ? 0.2 : 0.12), dark ? colors.onSuccessContainer : colors.success),
      StatusTone.warn => (dot.withValues(alpha: dark ? 0.2 : 0.12), dark ? colors.onWarningContainer : colors.warning),
      StatusTone.error => (dot.withValues(alpha: dark ? 0.2 : 0.12), dark ? colors.onDangerContainer : colors.danger),
      StatusTone.busy => (
        dot.withValues(alpha: dark ? 0.2 : 0.1),
        dark ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.primary,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bg, fg) = colorsFor(context, tone);
    final duration = AppMotion.of(context, AppMotion.standard);
    final style = AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: fg, height: 1.2));
    Widget chip = AnimatedContainer(
      duration: duration,
      curve: AppMotion.std,
      constraints: const BoxConstraints(minHeight: height),
      padding: const EdgeInsets.symmetric(horizontal: padding),
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedStatusDot(tone: tone, size: 6),
          const SizedBox(width: 6),
          _SizeGlide(
            child: AnimatedSwitcher(
              duration: duration,
              switchInCurve: AppMotion.std,
              switchOutCurve: AppMotion.std,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
              child: AnimatedDefaultTextStyle(
                key: ValueKey(label),
                duration: duration,
                style: style,
                child: Text(label, maxLines: 1, softWrap: false),
              ),
            ),
          ),
        ],
      ),
    );
    final tap = feelTap(onTap);
    if (tap != null) {
      chip = Pressable(
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: tap, child: chip),
        ),
      );
    }
    return Semantics(
      container: true,
      button: tap != null,
      onTap: tap,
      label: label,
      excludeSemantics: true,
      child: chip,
    );
  }
}

class _SizeGlide extends StatelessWidget {
  const _SizeGlide({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.standard);
    if (duration == Duration.zero) return child;
    return SmoothSize(duration: duration, curve: AppMotion.std, alignment: Alignment.centerLeft, child: child);
  }
}
