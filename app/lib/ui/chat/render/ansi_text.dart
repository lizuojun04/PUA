// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import '../../theme/semantic_colors.dart';

final _csi = RegExp('\x1B\\[([0-9;?]*)([A-Za-z])');

final _osc = RegExp('\x1B\\][^\x07\x1B]*(?:\x07|\x1B\\\\)');

String stripAnsi(String input) => input.replaceAll(_osc, '').replaceAll(_csi, '');

bool hasAnsi(String input) => input.contains('\x1B');

String stripOsc(String input) => input.replaceAll(_osc, '');

const _escapeLookBack = 4096;

(int, int)? ansiEscapeAround(String text, int index) {
  if (index <= 0 || index >= text.length) return null;
  var esc = -1;
  final floor = index > _escapeLookBack ? index - _escapeLookBack : 0;
  for (var i = index - 1; i >= floor; i--) {
    if (text.codeUnitAt(i) == 0x1B) {
      esc = i;
      break;
    }
  }
  if (esc < 0 || esc + 1 >= text.length) return null;
  final kind = text.codeUnitAt(esc + 1);
  if (kind == 0x5D) {
    final limit = esc + _escapeLookBack < text.length ? esc + _escapeLookBack : text.length;
    for (var i = esc + 2; i < limit; i++) {
      final c = text.codeUnitAt(i);
      if (c == 0x07) return i >= index ? (esc, i + 1) : null;
      if (c == 0x1B) {
        final st = i + 1 < text.length && text.codeUnitAt(i + 1) == 0x5C;
        final end = st ? i + 2 : i;
        return end > index ? (esc, end) : null;
      }
    }
    return null;
  }
  if (kind == 0x5C) return index == esc + 1 ? (esc, esc + 2) : null;
  if (kind != 0x5B) return null;
  final (params, end) = _csiAt(text, esc);
  if (end > 0) return end > index ? (esc, end) : null;
  return params >= index ? (esc, index) : null;
}

const _csiMax = 4000;

(int, int) _csiAt(String text, int esc) {
  var i = esc + 2;
  final limit = esc + _csiMax < text.length ? esc + _csiMax : text.length;
  while (i < limit) {
    final c = text.codeUnitAt(i);
    if (!((c >= 0x30 && c <= 0x39) || c == 0x3B || c == 0x3F)) break;
    i++;
  }
  if (i >= limit) return (i, -1);
  final c = text.codeUnitAt(i);
  final letter = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
  return (i, letter ? i + 1 : -1);
}

class SgrCarry {
  SgrCarry(this.source);

  final String source;

  int escapeChars = 0;

  String? _fg;
  String? _bg;
  bool _bold = false;
  bool _italic = false;
  bool _underline = false;
  String? _prefix = '';

  int _next = -2;
  int _from = 0;

  void advanceTo(int end) {
    while (true) {
      if (_next == -2) _next = source.indexOf('\x1B', _from);
      if (_next < 0 || _next >= end) return;
      final esc = _next;
      final csi = esc + 1 < source.length && source.codeUnitAt(esc + 1) == 0x5B;
      final (params, stop) = csi ? _csiAt(source, esc) : (esc, -1);
      if (stop > end) return;
      _from = esc + 1;
      _next = -2;
      if (stop < 0) continue;
      escapeChars += stop - esc;
      if (source.codeUnitAt(params) == 0x6D) _apply(source.substring(esc + 2, params));
    }
  }

  void _apply(String raw) {
    final params = (raw.isEmpty ? '0' : raw).split(';').map((s) => int.tryParse(s) ?? 0).toList();
    for (var i = 0; i < params.length; i++) {
      final code = params[i];
      switch (code) {
        case 0:
          _fg = _bg = null;
          _bold = _italic = _underline = false;
        case 1:
          _bold = true;
        case 3:
          _italic = true;
        case 4:
          _underline = true;
        case 22:
          _bold = false;
        case 23:
          _italic = false;
        case 24:
          _underline = false;
        case 39:
          _fg = null;
        case 49:
          _bg = null;
        case (>= 30 && <= 37) || (>= 90 && <= 97):
          _fg = '$code';
        case (>= 40 && <= 47) || (>= 100 && <= 107):
          _bg = '$code';
        case 38 || 48:
          if (i + 1 >= params.length) break;
          String? colour;
          if (params[i + 1] == 5) {
            if (i + 2 >= params.length) {
              i += 1;
            } else {
              final n = params[i + 2];
              if (n >= 0 && n <= 255) colour = '$code;5;$n';
              i += 2;
            }
          } else if (params[i + 1] == 2) {
            if (i + 4 >= params.length) {
              i = params.length - 1;
            } else {
              colour = '$code;2;${params[i + 2]};${params[i + 3]};${params[i + 4]}';
              i += 4;
            }
          }
          if (colour != null) {
            if (code == 38) {
              _fg = colour;
            } else {
              _bg = colour;
            }
          }
      }
    }
    _prefix = null;
  }

  String get prefix {
    if (_prefix case final cached?) return cached;
    final parts = [if (_bold) '1', if (_italic) '3', if (_underline) '4', ?_fg, ?_bg];
    return _prefix = parts.isEmpty ? '' : '\x1B[${parts.join(';')}m';
  }
}

class _SgrState {
  Color? fg;
  Color? bg;
  bool bold = false;
  bool italic = false;
  bool underline = false;

  void reset() {
    fg = null;
    bg = null;
    bold = false;
    italic = false;
    underline = false;
  }

  TextStyle apply(TextStyle base) => base.copyWith(
    color: fg ?? base.color,
    backgroundColor: bg ?? base.backgroundColor,
    fontWeight: bold ? FontWeight.w600 : base.fontWeight,
    fontStyle: italic ? FontStyle.italic : base.fontStyle,
    decoration: underline ? TextDecoration.underline : base.decoration,
  );
}

TextSpan parseAnsi(String input, TextStyle base, List<Color> ansi16) {
  final source = input.replaceAll(_osc, '');
  if (!hasAnsi(source)) return TextSpan(text: source, style: base);
  final children = <TextSpan>[];
  final sgr = _SgrState();
  var last = 0;
  void flushText(int end) {
    if (end > last) {
      children.add(TextSpan(text: source.substring(last, end), style: sgr.apply(base)));
    }
  }

  for (final m in _csi.allMatches(source)) {
    flushText(m.start);
    last = m.end;
    if (m[2] != 'm') continue;
    final params = (m[1]!.isEmpty ? '0' : m[1]!).split(';').map((s) => int.tryParse(s) ?? 0).toList();
    var i = 0;
    while (i < params.length) {
      final code = params[i];
      switch (code) {
        case 0:
          sgr.reset();
        case 1:
          sgr.bold = true;
        case 3:
          sgr.italic = true;
        case 4:
          sgr.underline = true;
        case 22:
          sgr.bold = false;
        case 23:
          sgr.italic = false;
        case 24:
          sgr.underline = false;
        case 39:
          sgr.fg = null;
        case 49:
          sgr.bg = null;
        case >= 30 && <= 37:
          sgr.fg = ansi16[code - 30];
        case >= 90 && <= 97:
          sgr.fg = ansi16[code - 82];
        case >= 40 && <= 47:
          sgr.bg = ansi16[code - 40].withValues(alpha: 0.18);
        case >= 100 && <= 107:
          sgr.bg = ansi16[code - 92].withValues(alpha: 0.18);
        case 38 || 48:
          final (color, consumed) = _extendedColor(params, i, ansi16);
          if (code == 38) {
            sgr.fg = color ?? sgr.fg;
          } else {
            sgr.bg = color?.withValues(alpha: 0.18) ?? sgr.bg;
          }
          i += consumed;
        default:
          break;
      }
      i++;
    }
  }
  flushText(source.length);
  return TextSpan(style: base, children: children);
}

(Color?, int) _extendedColor(List<int> params, int i, List<Color> ansi16) {
  if (i + 1 >= params.length) return (null, 0);
  switch (params[i + 1]) {
    case 5:
      if (i + 2 >= params.length) return (null, 1);
      return (_xterm256(params[i + 2], ansi16), 2);
    case 2:
      if (i + 4 >= params.length) return (null, params.length - i - 1);
      return (
        Color.fromARGB(255, params[i + 2].clamp(0, 255), params[i + 3].clamp(0, 255), params[i + 4].clamp(0, 255)),
        4,
      );
    default:
      return (null, 0);
  }
}

Color? _xterm256(int n, List<Color> ansi16) {
  if (n < 0 || n > 255) return null;
  if (n < 16) return ansi16[n];
  if (n < 232) {
    final v = n - 16;
    const steps = [0, 95, 135, 175, 215, 255];
    return Color.fromARGB(255, steps[v ~/ 36], steps[(v % 36) ~/ 6], steps[v % 6]);
  }
  final gray = 8 + (n - 232) * 10;
  return Color.fromARGB(255, gray, gray, gray);
}

class AnsiText extends StatefulWidget {
  const AnsiText({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<AnsiText> createState() => _AnsiTextState();
}

class _AnsiTextState extends State<AnsiText> {
  TextSpan? _span;
  String? _parsedText;
  TextStyle? _parsedStyle;
  List<Color>? _parsedPalette;

  @override
  Widget build(BuildContext context) {
    final palette = DshColors.of(context).ansi;
    if (_span == null ||
        _parsedText != widget.text ||
        _parsedStyle != widget.style ||
        !identical(_parsedPalette, palette)) {
      _span = parseAnsi(widget.text, widget.style, palette);
      _parsedText = widget.text;
      _parsedStyle = widget.style;
      _parsedPalette = palette;
    }
    return SelectableText.rich(_span!);
  }
}
