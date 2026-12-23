// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import 'accent.dart';
import 'palette.dart';

Map<String, TextStyle> dshHighlightTheme(
  Brightness brightness, [
  AppAccent accent = AppAccent.mist,
  ThemeSyntaxColors? syntax,
]) {
  final dark = brightness == Brightness.dark;
  final n = NeutralTones.forAccent(accent);
  final neutral = _neutralTheme(dark, n);
  if (syntax == null) return neutral;
  return _themed.putIfAbsent((dark, n, syntax), () {
    if (_themed.length > 16) _themed.clear();
    final themed = {...neutral};
    void paint(Color? color, List<String> scopes) {
      if (color == null) return;
      for (final scope in scopes) {
        themed[scope] = themed[scope]?.copyWith(color: color) ?? TextStyle(color: color);
      }
    }

    paint(syntax.keyword, const ['keyword', 'literal', 'doctag', 'template-tag', 'selector-tag', 'name']);
    paint(syntax.string, const ['string', 'regexp', 'char.escape']);
    paint(syntax.number, const ['number', 'symbol', 'bullet']);
    paint(syntax.comment, const ['comment', 'quote']);
    paint(syntax.function, const ['title', 'title.function', 'title.function.invoke', 'function', 'section', 'link']);
    paint(syntax.type, const [
      'title.class',
      'title.class.inherited',
      'type',
      'built_in',
      'selector-class',
      'selector-id',
    ]);
    return themed;
  });
}

final _themed = <(bool, NeutralTones, ThemeSyntaxColors), Map<String, TextStyle>>{};

@immutable
class ThemeSyntaxColors {
  const ThemeSyntaxColors({this.keyword, this.string, this.number, this.comment, this.function, this.type});

  final Color? keyword;
  final Color? string;
  final Color? number;
  final Color? comment;
  final Color? function;
  final Color? type;

  @override
  bool operator ==(Object other) =>
      other is ThemeSyntaxColors &&
      other.keyword == keyword &&
      other.string == string &&
      other.number == number &&
      other.comment == comment &&
      other.function == function &&
      other.type == type;

  @override
  int get hashCode => Object.hash(keyword, string, number, comment, function, type);
}

Map<String, TextStyle> _neutralTheme(bool dark, NeutralTones n) {
  final base = dark ? _dark : _light;
  if (identical(n, NeutralTones.defaults)) return base;
  return _tinted.putIfAbsent((dark, n), () {
    if (_tinted.length > 16) _tinted.clear();
    final root = dark ? n.paper : n.ink;
    final comment = dark ? n.commentDark : n.comment;
    final punct = dark ? n.paperMuted : n.inkMuted;
    return {
      ...base,
      'root': TextStyle(color: root),
      'comment': TextStyle(color: comment, fontStyle: FontStyle.italic),
      'quote': TextStyle(color: comment, fontStyle: FontStyle.italic),
      'operator': TextStyle(color: punct),
      'punctuation': TextStyle(color: punct),
    };
  });
}

final _tinted = <(bool, NeutralTones), Map<String, TextStyle>>{};

const _light = <String, TextStyle>{
  'root': TextStyle(color: Color(0xFF1E232E)),
  'keyword': TextStyle(color: Color(0xFF6A499B)),
  'doctag': TextStyle(color: Color(0xFF6A499B)),
  'template-tag': TextStyle(color: Color(0xFF6A499B)),
  'selector-tag': TextStyle(color: Color(0xFF6A499B)),
  'name': TextStyle(color: Color(0xFF6A499B)),
  'string': TextStyle(color: Color(0xFF336F43)),
  'regexp': TextStyle(color: Color(0xFF336F43)),
  'meta-string': TextStyle(color: Color(0xFF336F43)),
  'char.escape_': TextStyle(color: Color(0xFF336F43)),
  'number': TextStyle(color: Color(0xFF90561A)),
  'literal': TextStyle(color: Color(0xFF90561A)),
  'symbol': TextStyle(color: Color(0xFF90561A)),
  'bullet': TextStyle(color: Color(0xFF90561A)),
  'comment': TextStyle(color: Color(0xFF636975), fontStyle: FontStyle.italic),
  'quote': TextStyle(color: Color(0xFF636975), fontStyle: FontStyle.italic),
  'title': TextStyle(color: Color(0xFF2C5CA3)),
  'title.function_': TextStyle(color: Color(0xFF2C5CA3)),
  'function': TextStyle(color: Color(0xFF2C5CA3)),
  'section': TextStyle(color: Color(0xFF2C5CA3), fontWeight: FontWeight.w600),
  'link': TextStyle(color: Color(0xFF2C5CA3), decoration: TextDecoration.underline),
  'title.class_': TextStyle(color: Color(0xFF006E77)),
  'class-title': TextStyle(color: Color(0xFF006E77)),
  'type': TextStyle(color: Color(0xFF006E77)),
  'built_in': TextStyle(color: Color(0xFF006E77)),
  'selector-class': TextStyle(color: Color(0xFF006E77)),
  'selector-id': TextStyle(color: Color(0xFF006E77)),
  'attr': TextStyle(color: Color(0xFF97464F)),
  'attribute': TextStyle(color: Color(0xFF97464F)),
  'property': TextStyle(color: Color(0xFF97464F)),
  'selector-attr': TextStyle(color: Color(0xFF97464F)),
  'selector-pseudo': TextStyle(color: Color(0xFF97464F)),
  'meta': TextStyle(color: Color(0xFF726042)),
  'meta keyword': TextStyle(color: Color(0xFF726042)),
  'operator': TextStyle(color: Color(0xFF4F5562)),
  'punctuation': TextStyle(color: Color(0xFF4F5562)),
  'addition': TextStyle(color: Color(0xFF1F613C), backgroundColor: Color(0xFFDCF4E3)),
  'deletion': TextStyle(color: Color(0xFF923A37), backgroundColor: Color(0xFFFFE4E2)),
  'emphasis': TextStyle(fontStyle: FontStyle.italic),
  'strong': TextStyle(fontWeight: FontWeight.bold),
};

const _dark = <String, TextStyle>{
  'root': TextStyle(color: Color(0xFFE6E9F0)),
  'keyword': TextStyle(color: Color(0xFFC4ACF2)),
  'doctag': TextStyle(color: Color(0xFFC4ACF2)),
  'template-tag': TextStyle(color: Color(0xFFC4ACF2)),
  'selector-tag': TextStyle(color: Color(0xFFC4ACF2)),
  'name': TextStyle(color: Color(0xFFC4ACF2)),
  'string': TextStyle(color: Color(0xFF97D2A2)),
  'regexp': TextStyle(color: Color(0xFF97D2A2)),
  'meta-string': TextStyle(color: Color(0xFF97D2A2)),
  'char.escape_': TextStyle(color: Color(0xFF97D2A2)),
  'number': TextStyle(color: Color(0xFFF2BB8A)),
  'literal': TextStyle(color: Color(0xFFF2BB8A)),
  'symbol': TextStyle(color: Color(0xFFF2BB8A)),
  'bullet': TextStyle(color: Color(0xFFF2BB8A)),
  'comment': TextStyle(color: Color(0xFF868C97), fontStyle: FontStyle.italic),
  'quote': TextStyle(color: Color(0xFF868C97), fontStyle: FontStyle.italic),
  'title': TextStyle(color: Color(0xFF95BDF8)),
  'title.function_': TextStyle(color: Color(0xFF95BDF8)),
  'function': TextStyle(color: Color(0xFF95BDF8)),
  'section': TextStyle(color: Color(0xFF95BDF8), fontWeight: FontWeight.w600),
  'link': TextStyle(color: Color(0xFF95BDF8), decoration: TextDecoration.underline),
  'title.class_': TextStyle(color: Color(0xFF85CFD8)),
  'class-title': TextStyle(color: Color(0xFF85CFD8)),
  'type': TextStyle(color: Color(0xFF85CFD8)),
  'built_in': TextStyle(color: Color(0xFF85CFD8)),
  'selector-class': TextStyle(color: Color(0xFF85CFD8)),
  'selector-id': TextStyle(color: Color(0xFF85CFD8)),
  'attr': TextStyle(color: Color(0xFFECA4A9)),
  'attribute': TextStyle(color: Color(0xFFECA4A9)),
  'property': TextStyle(color: Color(0xFFECA4A9)),
  'selector-attr': TextStyle(color: Color(0xFFECA4A9)),
  'selector-pseudo': TextStyle(color: Color(0xFFECA4A9)),
  'meta': TextStyle(color: Color(0xFFBFAF95)),
  'meta keyword': TextStyle(color: Color(0xFFBFAF95)),
  'operator': TextStyle(color: Color(0xFFB6BBC5)),
  'punctuation': TextStyle(color: Color(0xFFB6BBC5)),
  'addition': TextStyle(color: Color(0xFF98D5AC), backgroundColor: Color(0xFF1C3424)),
  'deletion': TextStyle(color: Color(0xFFF2A7A1), backgroundColor: Color(0xFF422423)),
  'emphasis': TextStyle(fontStyle: FontStyle.italic),
  'strong': TextStyle(fontWeight: FontWeight.bold),
};

ThemeSyntaxColors tokyoSyntax(Brightness brightness) => brightness == Brightness.dark
    ? const ThemeSyntaxColors(
        keyword: Color(0xffbb9af7),
        string: Color(0xff9ece6a),
        number: Color(0xffff9e64),
        comment: Color(0xff565f89),
        function: Color(0xff7aa2f7),
        type: Color(0xff2ac3de),
      )
    : const ThemeSyntaxColors(
        keyword: Color(0xff9854f1),
        string: Color(0xff587539),
        number: Color(0xffb15c00),
        comment: Color(0xff848cb5),
        function: Color(0xff2e7de9),
        type: Color(0xff188092),
      );

Color tokyoForeground(Brightness brightness) =>
    brightness == Brightness.dark ? const Color(0xffc0caf5) : const Color(0xff3760bf);

final _tokyo = <Brightness, Map<String, TextStyle>>{};

Map<String, TextStyle> tokyoHighlightTheme(Brightness brightness) => _tokyo.putIfAbsent(brightness, () {
  final syntax = tokyoSyntax(brightness);
  final dark = brightness == Brightness.dark;
  final operatorStyle = TextStyle(color: dark ? const Color(0xff89ddff) : const Color(0xff006a83));
  final propertyStyle = TextStyle(color: dark ? const Color(0xff7dcfff) : const Color(0xff007197));
  return {
    ...dshHighlightTheme(brightness, AppAccent.mist, syntax),
    'root': TextStyle(color: tokyoForeground(brightness)),
    'keyword': TextStyle(color: syntax.keyword, fontStyle: FontStyle.italic),
    'literal': TextStyle(color: syntax.number),
    'operator': operatorStyle,
    'punctuation': operatorStyle,
    'property': propertyStyle,
    'attr': propertyStyle,
    'meta': TextStyle(color: syntax.function),
  };
});
