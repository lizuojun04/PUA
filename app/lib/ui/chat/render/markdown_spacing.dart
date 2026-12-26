import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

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

const markdownCellPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
final _pendingTables = <RenderTable>{};

void scheduleTableSpacing(RenderBox cell) {
  final table = cell.parent;
  if (table is! RenderTable || !_pendingTables.add(table)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _pendingTables.remove(table);
    if (!table.attached || !table.hasSize) return;
    final body = Iterable.generate(table.rows - 1, (i) => table.row(i + 1));
    final gap = markdownRowGap(body.expand((row) => row));
    for (var i = 1; i < table.rows; i++) {
      final cells = table.row(i);
      final height = i == table.rows - 1 ? 0.0 : gap;
      for (final cell in cells) {
        final padding = _first<RenderPadding>(cell);
        if (padding == null) continue;
        padding.padding = markdownCellPadding.copyWith(bottom: markdownCellPadding.bottom + height);
      }
    }
  });
}
