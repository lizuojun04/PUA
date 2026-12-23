import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'dsh_ui_model.dart';

int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;
Color _opaque(int rgb) => Color(0xFF000000 | rgb);

int _mix(int from, int to, double amount) {
  int channel(int shift) => (((from >> shift) & 255) * (1 - amount) + ((to >> shift) & 255) * amount).round();
  return (channel(16) << 16) | (channel(8) << 8) | channel(0);
}

double _luminance(int rgb) {
  double channel(int shift) {
    final c = ((rgb >> shift) & 255) / 255;
    return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
}

@immutable
class DshUiPluginTones {
  const DshUiPluginTones._({
    required this.surface,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.hairline,
    required this.line,
    required this.well,
    required this.wellInk,
    required this.wellMuted,
    required this.tint,
    required this.onTint,
    required this.accentLine,
    required this.inactive,
  });

  factory DshUiPluginTones.of(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final surface = _rgb(colors.surface);
    final ink = _rgb(colors.onSurface);
    final muted = _rgb(colors.onSurfaceVariant);
    final accent = _rgb(colors.primary);
    final dark = _luminance(surface) < 0.18;
    final well = _mix(surface, ink, dark ? 0.07 : 0.045);
    final tint = _mix(surface, accent, dark ? 0.22 : 0.12);
    return DshUiPluginTones._(
      surface: colors.surface,
      ink: colors.onSurface,
      muted: colors.onSurfaceVariant,
      accent: colors.primary,
      hairline: _opaque(_mix(surface, ink, dark ? 0.16 : 0.13)),
      line: _opaque(dshUiReadableColor(_mix(surface, ink, 0.42), surface, minimum: 3)),
      well: _opaque(well),
      wellInk: _opaque(dshUiReadableColor(ink, well)),
      wellMuted: _opaque(dshUiReadableColor(muted, well)),
      tint: _opaque(tint),
      onTint: _opaque(dshUiReadableColor(accent, tint)),
      accentLine: _opaque(dshUiReadableColor(dshUiReadableColor(accent, tint, minimum: 3), well, minimum: 3)),
      inactive: _opaque(_mix(surface, muted, 0.5)),
    );
  }

  final Color surface;
  final Color ink;
  final Color muted;

  final Color accent;

  final Color hairline;

  final Color line;

  final Color well;
  final Color wellInk;
  final Color wellMuted;

  final Color tint;

  final Color onTint;

  final Color accentLine;

  final Color inactive;
}
