import 'package:flutter/rendering.dart';

T? _first<T extends RenderObject>(RenderObject root) {
  if (root is T) return root;
  T? result;
  root.visitChildren((node) => result ??= _first<T>(node));
  return result;
}

double markdownRowGap(Iterable<RenderBox> cells) =>
    cells.map(_wrappedLineHeight).firstWhere((height) => height > 0, orElse: () => 0.0);

double _wrappedLineHeight(RenderBox child) {
  final paragraph = _first<RenderParagraph>(child);
  if (paragraph == null || !paragraph.hasSize) return 0;
  final text = paragraph.text.toPlainText();
  final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: text.length));
  if (boxes.isEmpty || (boxes.first.bottom > boxes.last.top && !text.contains('\n'))) return 0;
  return boxes.first.bottom - boxes.first.top;
}
