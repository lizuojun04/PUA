import 'package:flutter/material.dart';

import '../../../desktop/platform.dart';
import '../../theme/theme.dart';
import 'code_viewport.dart';

final _wide = RegExp(r'[\p{Script=Han}\u3000-\u303f\uff01-\uff60\uffe0-\uffe6]+', unicode: true);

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

class NumberedCode extends StatelessWidget {
  const NumberedCode({
    super.key,
    required this.source,
    required this.style,
    required this.firstLine,
    required this.lineCount,
    required this.dense,
    required this.wrap,
    required this.maxHeight,
  });

  final TextSpan source;
  final TextStyle style;
  final int firstLine;
  final int lineCount;
  final bool dense;
  final bool wrap;
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    final numberStyle = AppType.tabular(style.copyWith(color: DshColors.of(context).lineNumberFg));
    final left = dense ? 12.0 : 16.0;
    final padding = EdgeInsets.fromLTRB(12, dense ? 4 : 12, left, 12);
    final strut = StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final width = TextPainter.computeWidth(
      text: TextSpan(text: '${firstLine + lineCount - 1}', style: numberStyle),
      textDirection: direction,
      textScaler: scaler,
    ).ceilToDouble();
    return LayoutBuilder(
      builder: (context, box) {
        String numbers;
        if (wrap) {
          // Use the same shaped spans, strut and scale as the selectable code.
          // Only a hard break advances the source line number.
          final painter = TextPainter(
            text: TextSpan(style: DefaultTextStyle.of(context).style, children: [source]),
            textDirection: direction,
            locale: Localizations.maybeLocaleOf(context),
            textScaler: scaler,
            strutStyle: strut,
          )..layout(maxWidth: (box.maxWidth - left - width - padding.horizontal).clamp(0, double.infinity));
          final lines = painter.computeLineMetrics();
          painter.dispose();
          var next = firstLine;
          numbers = List.generate(lines.length, (i) => i == 0 || lines[i - 1].hardBreak ? '${next++}' : '').join('\n');
        } else {
          numbers = List.generate(lineCount, (i) => '${firstLine + i}').join('\n');
        }
        return CodeViewport(
          wrap: wrap,
          maxHeight: maxHeight,
          gutter: Padding(
            padding: EdgeInsets.fromLTRB(left, padding.top, 0, padding.bottom),
            child: SizedBox(
              width: width,
              child: SelectionContainer.disabled(
                child: Text(
                  numbers,
                  style: numberStyle,
                  strutStyle: strut,
                  softWrap: false,
                  textAlign: TextAlign.right,
                ),
              ),
            ),
          ),
          child: Padding(
            padding: padding,
            child: Text.rich(source, strutStyle: strut),
          ),
        );
      },
    );
  }
}
