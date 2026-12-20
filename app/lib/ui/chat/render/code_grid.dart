import 'package:flutter/material.dart';

import '../../../desktop/platform.dart';
import '../../theme/typography.dart';

final _wide = RegExp(r'[\p{Script=Han}\u3000-\u303f\uff01-\uff60\uffe0-\uffe6]+', unicode: true);

/// JetBrains Mono advances 0.6 em per cell. CJK sans advances one em;
/// scale just those glyphs to two cells without changing the row pitch.
/// Keep real text for selection and copy, including inside coloured tokens.
TextSpan codeGrid(BuildContext context, TextSpan source, TextStyle base) {
  if (!isDesktop) return source;
  final body = AppType.chatBody(context);
  const scale = 1.2;
  final wide = TextStyle(
    fontFamily: body.fontFamily ?? 'sans-serif',
    fontFamilyFallback: body.fontFamilyFallback,
    fontSize: base.fontSize! * scale,
    height: base.height! / scale,
    fontStyle: FontStyle.normal,
    letterSpacing: 0,
  );

  TextSpan visit(TextSpan span) {
    final text = span.text;
    final children = span.children;
    if (text != null && _wide.hasMatch(text)) {
      final runs = <TextSpan>[];
      var start = 0;
      for (final match in _wide.allMatches(text)) {
        if (start < match.start) runs.add(TextSpan(text: text.substring(start, match.start)));
        runs.add(TextSpan(text: match[0], style: wide));
        start = match.end;
      }
      if (start < text.length) runs.add(TextSpan(text: text.substring(start)));
      return TextSpan(style: span.style, children: [...runs, ...?children]);
    }
    if (children == null) return span;
    List<InlineSpan>? updated;
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (child is! TextSpan) continue;
      final result = visit(child);
      if (!identical(result, child)) (updated ??= children.toList())[i] = result;
    }
    return updated == null ? span : TextSpan(style: span.style, text: text, children: updated);
  }

  return visit(source);
}
