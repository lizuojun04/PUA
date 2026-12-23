import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart' show TerminalTheme;

import '../theme/theme.dart';

@immutable
class TerminalPalette {
  TerminalPalette._(AppAccent accent) : this._from(accent, NeutralTones.forAccent(accent));

  TerminalPalette._from(AppAccent accent, NeutralTones n)
    : background = n.terminal,
      key = n.terminalKey,
      foreground = n.paper,
      muted = n.paperFaint,
      accent = _softAccent(accent),
      _ansi = DshColors.dark.ansi;

  static TerminalPalette of(BuildContext context) => forAccent(DshSurfaces.of(context).accent);

  static TerminalPalette forAccent(AppAccent accent) {
    final hit = _cache[accent];
    if (hit != null) return hit;
    if (_cache.length > 8) _cache.clear();
    return _cache[accent] = TerminalPalette._(accent);
  }

  static final _cache = <AppAccent, TerminalPalette>{};

  final Color background;

  final Color key;

  final Color foreground;

  final Color muted;

  final Color accent;

  final List<Color> _ansi;

  Color get hairline => Colors.white.withValues(alpha: 0.06);

  late final TerminalTheme theme = _theme(cursor: accent);

  late final TerminalTheme quiet = _theme(cursor: const Color(0x00000000));

  static const _mistSoft = Color(0xFF9DB4FF);

  static Color _softAccent(AppAccent accent) {
    if (accent == AppAccent.mist) return _mistSoft;
    final base = Oklch.fromColor(AppAccent.mist.seedDark);
    final own = Oklch.fromColor(accent.seedDark);
    return retint(_mistSoft, hueShift: own.h - base.h, chromaScale: own.c / base.c);
  }

  TerminalTheme _theme({required Color cursor}) {
    final ansi = _ansi;
    return TerminalTheme(
      cursor: cursor,
      selection: accent.withValues(alpha: 0.32),
      foreground: foreground,
      background: background,
      black: ansi[0],
      red: ansi[1],
      green: ansi[2],
      yellow: ansi[3],
      blue: ansi[4],
      magenta: ansi[5],
      cyan: ansi[6],
      white: ansi[7],
      brightBlack: ansi[8],
      brightRed: ansi[9],
      brightGreen: ansi[10],
      brightYellow: ansi[11],
      brightBlue: ansi[12],
      brightMagenta: ansi[13],
      brightCyan: ansi[14],
      brightWhite: ansi[15],
      searchHitBackground: DshColors.dark.warning,
      searchHitBackgroundCurrent: DshColors.dark.success,
      searchHitForeground: background,
    );
  }
}
