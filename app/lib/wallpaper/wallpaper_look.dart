import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../themes/accent.dart';
import '../themes/oklch.dart';
import '../themes/palette.dart';
import '../themes/semantic_colors.dart';
import '../themes/surfaces.dart';

const double wallpaperContrast = 4.6;

double contrastOf(double a, double b) => (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);

@immutable
class WallpaperLook {
  const WallpaperLook({
    required this.brightness,
    required this.veilTop,
    required this.veilBottom,
    required this.bound,
    required this.edgeBound,
    this.lift = 0,
  });

  factory WallpaperLook.forAccent(AppAccent accent, Brightness brightness) =>
      _cache[(accent, brightness)] ??= _make(accent, brightness);

  factory WallpaperLook.of(BuildContext context) {
    final theme = Theme.of(context);
    return WallpaperLook.forAccent(DshSurfaces.of(context).accent, theme.brightness);
  }

  static final _cache = <(AppAccent, Brightness), WallpaperLook>{};

  static const deepen = 0.55;

  static WallpaperLook _make(AppAccent accent, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final surfaces = dark ? DshSurfaces.dark(accent) : DshSurfaces.light(accent);
    final scheme = dark ? DshPalette.darkScheme(accent) : DshPalette.lightScheme(accent);
    final secondary = scheme.onSurfaceVariant.computeLuminance();
    final bound = dark ? (secondary + 0.05) / wallpaperContrast - 0.05 : wallpaperContrast * (secondary + 0.05) - 0.05;
    final lift = dark
        ? [
            for (final g in [surfaces.card, surfaces.pill]) ...[g.fill.a, g.fallbackFill.a],
          ].reduce(math.max)
        : 0.0;
    double lum(Color c) => liftOf(c, lift).computeLuminance();
    final top = lum(surfaces.backdropTop);
    final bottom = lum(surfaces.backdropBottom);
    final page = dark ? math.max(top, bottom) : math.min(top, bottom);
    Color veil(Color c) => dark ? Color.lerp(c, const Color(0xFF000000), deepen)! : c;
    return WallpaperLook(
      brightness: brightness,
      veilTop: veil(surfaces.backdropTop),
      veilBottom: veil(surfaces.backdropBottom),
      bound: bound,
      edgeBound: (bound + page) / 2,
      lift: lift,
    );
  }

  static Color liftOf(Color c, double lift) =>
      lift <= 0 ? c : Color.alphaBlend(const Color(0xFFFFFFFF).withValues(alpha: lift), c);

  final Brightness brightness;

  final Color veilTop;
  final Color veilBottom;

  final double bound;

  final double edgeBound;

  final double lift;

  bool get dark => brightness == Brightness.dark;

  bool fits(double l, double limit) => dark ? l <= limit : l >= limit;

  double worstContrast(Color text) => contrastOf(text.computeLuminance(), bound);

  Color guard(Color color) {
    if (worstContrast(color) >= wallpaperContrast) return color;
    final o = Oklch.fromColor(color);
    var lo = o.l;
    var hi = dark ? 1.0 : 0.0;
    for (var i = 0; i < 24; i++) {
      final mid = (lo + hi) / 2;
      if (worstContrast(o.copyWith(l: mid).toColor(alpha: color.a)) >= wallpaperContrast) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return o.copyWith(l: hi).toColor(alpha: color.a);
  }

  ThemeData guardTheme(ThemeData theme) {
    final scheme = theme.colorScheme;
    final colors = theme.extension<DshColors>();
    return theme.copyWith(
      colorScheme: scheme.copyWith(
        primary: guard(scheme.primary),
        secondary: guard(scheme.secondary),
        tertiary: guard(scheme.tertiary),
        error: guard(scheme.error),
        onSurfaceVariant: guard(scheme.onSurfaceVariant),
        onSurface: guard(scheme.onSurface),
      ),
      extensions: [
        for (final e in theme.extensions.values)
          if (e is! DshColors) e,
        if (colors != null)
          colors.copyWith(
            textTertiary: guard(colors.textTertiary),
            success: guard(colors.success),
            warning: guard(colors.warning),
            danger: guard(colors.danger),
            info: guard(colors.info),
          ),
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WallpaperLook &&
      other.brightness == brightness &&
      other.veilTop == veilTop &&
      other.veilBottom == veilBottom &&
      other.bound == bound &&
      other.edgeBound == edgeBound &&
      other.lift == lift;

  @override
  int get hashCode => Object.hash(brightness, veilTop, veilBottom, bound, edgeBound, lift);
}
