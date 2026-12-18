import 'package:flutter/material.dart';
import '../theme/surfaces.dart';
/// High-legibility glass for floating dialogue cards, composer, and invitation
/// cards over the live stage or custom wallpaper.
GlassStyle companionCardGlass(BuildContext context) {
  final theme = Theme.of(context);
  final surfaces = DshSurfaces.of(context);
  final dark = theme.brightness == Brightness.dark;
  final sheet = surfaces.glass(GlassTier.sheet);
  if (dark) {
    final base = Color.lerp(surfaces.backdropBottom, surfaces.chrome.fallbackFill, 0.55)!;
    return sheet.copyWith(
      fill: base.withValues(alpha: 0.78),
      fallbackFill: base.withValues(alpha: 0.95),
      hairline: Colors.white.withValues(alpha: 0.13),
      rim: Colors.white.withValues(alpha: 0.24),
      blurSigma: 24,
      saturation: 1.3,
      shadows: [
        BoxShadow(color: Colors.black.withValues(alpha: 0.32), blurRadius: 28, offset: const Offset(0, 10)),
        BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 5, offset: const Offset(0, 2)),
      ],
    );
  }
  return sheet.copyWith(
    fill: Colors.white.withValues(alpha: 0.82),
    fallbackFill: Colors.white.withValues(alpha: 0.96),
    hairline: theme.colorScheme.onSurface.withValues(alpha: 0.08),
    rim: Colors.white.withValues(alpha: 0.96),
    blurSigma: 24,
    saturation: 1.35,
    shadows: [
      BoxShadow(color: theme.colorScheme.shadow.withValues(alpha: 0.10), blurRadius: 24, offset: const Offset(0, 8)),
      BoxShadow(color: theme.colorScheme.shadow.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1)),
    ],
  );
}
