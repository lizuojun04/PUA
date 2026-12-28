import 'package:flutter/material.dart';

import '../plugins/client_plugins.dart';
import 'semantic_colors.dart';
import 'surfaces.dart';

class ClientStyle extends ThemeExtension<ClientStyle> {
  const ClientStyle({this.theme, this.icons});

  final ClientPlugin? theme;
  final ClientPlugin? icons;

  Map<String, Color> get colors => theme?.colors ?? const {};

  // A fixed plugin background needs matching system bars and Material surfaces.
  ThemeMode? get fixedMode {
    final background = colors['background'];
    if (background == null) return null;
    return ThemeData.estimateBrightnessForColor(background) == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
  }

  String? sessionGlyph({required bool current, required bool running}) =>
      icons?.sessions[current
          ? 'active'
          : running
          ? 'running'
          : 'idle'];

  @override
  ClientStyle copyWith({ClientPlugin? theme, ClientPlugin? icons}) =>
      ClientStyle(theme: theme ?? this.theme, icons: icons ?? this.icons);

  @override
  ClientStyle lerp(ClientStyle? other, double t) => other == null || t < 0.5 ? this : other;

  ColorScheme scheme(ColorScheme base) {
    if (theme == null) return base;
    final c = colors;
    return base.copyWith(
      primary: c['accent'],
      onPrimary: _ink(c['accent']),
      surface: c['background'],
      onSurface: c['text'],
      onSurfaceVariant: c['muted'],
      outline: c['border'],
      outlineVariant: c['border'],
      error: c['error'],
      onError: _ink(c['error']),
    );
  }

  DshColors semantic(DshColors base) {
    if (theme == null) return base;
    final c = colors;
    return base.copyWith(
      textTertiary: c['muted'],
      codeWellFg: c['code'],
      codeWellBorder: c['border'],
      success: c['success'],
      onSuccess: _ink(c['success']),
      danger: c['error'],
      onDanger: _ink(c['error']),
    );
  }

  DshSurfaces surfaces(DshSurfaces base) {
    final background = colors['background'];
    if (background == null) return base;
    return base.copyWith(
      backdropTop: background,
      backdropBottom: background,
      glowPrimary: Colors.transparent,
      glowSecondary: Colors.transparent,
    );
  }

  static Color? _ink(Color? background) => background == null
      ? null
      : ThemeData.estimateBrightnessForColor(background) == Brightness.dark
      ? Colors.white
      : Colors.black;
}

extension ClientTheme on ThemeData {
  ClientStyle get clientStyle => extension<ClientStyle>() ?? const ClientStyle();
}
