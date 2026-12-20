import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../common/edge_fade.dart';

/// The Markdown package's tableBuilder only receives plain text. Keep its
/// original cells (links, code, maths, images) and resize the rendered grid.
class MarkdownTableScrollBehavior extends EdgeFadeScrollBehavior {
  const MarkdownTableScrollBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    final viewport = super.buildScrollbar(context, child, details);
    if (axisDirectionToAxis(details.direction) != Axis.horizontal) return viewport;
    final colors = Theme.of(context).colorScheme;
    final grid = _ColumnHandles(color: colors.primary, child: viewport);
    // gpt_markdown reserves 8px under desktop tables, but its local ScrollbarTheme
    // hides the thumb after scrolling. Reuse that strip and its controller.
    // The package uses material_ui's Scrollbar, which shares Flutter's raw state.
    final bar = context.findAncestorStateOfType<RawScrollbarState<RawScrollbar>>();
    if (bar == null || bar.widget.controller != details.controller) return grid;
    return NotificationListener<ScrollNotification>(
      onNotification: (event) => event.depth == 0 && event.metrics.axis == Axis.horizontal,
      child: RawScrollbar(
        controller: details.controller,
        thumbVisibility: true,
        interactive: true,
        trackVisibility: true,
        thickness: 8,
        radius: const Radius.circular(4),
        thumbColor: colors.primary.withValues(alpha: .65),
        trackColor: colors.onSurface.withValues(alpha: .08),
        trackBorderColor: Colors.transparent,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        child: grid,
      ),
    );
  }
}

// Each header cell belongs to exactly one column, including when two tables
// have identical content. Widths follow the cell through relayouts.
final _widths = Expando<double>();
double? manualColumnWidth(RenderBox cell) => _widths[cell];

class _ColumnHandles extends SingleChildRenderObjectWidget {
  const _ColumnHandles({required this.color, required super.child});
  final Color color;
  @override
  _ResizeRegion createRenderObject(BuildContext context) => _ResizeRegion(color);
  @override
  void updateRenderObject(BuildContext context, _ResizeRegion renderObject) => renderObject.color = color;
}

class _ResizeRegion extends RenderMouseRegion {
  _ResizeRegion(this.color) : super(cursor: SystemMouseCursors.resizeColumn) {
    onEnter = (e) => _hover(e.localPosition);
    onHover = (e) => _hover(e.localPosition);
    onExit = (_) => _highlight(null);
    _drag
      ..dragStartBehavior = DragStartBehavior.down
      ..onUpdate = (e) {
        final cell = _held;
        if (cell == null || !cell.attached) return;
        _widths[cell] = math.max(40, _width + e.localPosition.dx - _start);
        cell.parent!.markNeedsLayout();
        markNeedsPaint();
      }
      ..onEnd = (_) {
        _release();
      }
      ..onCancel = _release;
  }

  Color color;
  final _drag = HorizontalDragGestureRecognizer();
  RenderTable? _table;
  RenderBox? _held, _hot;
  double _width = 0, _start = 0;

  @override
  void performLayout() {
    super.performLayout();
    _table = null;
    void find(RenderObject node) {
      if (_table != null) return;
      if (node is RenderTable) {
        _table = node;
      } else {
        node.visitChildren(find);
      }
    }

    find(child!);
  }

  RenderBox? _divider(Offset position) {
    final table = _table;
    if (table == null || !table.attached || table.rows == 0) return null;
    final point = table.globalToLocal(position, ancestor: this);
    if (point.dy < 0 || point.dy >= table.size.height) return null;
    for (final cell in table.row(0)) {
      final left = (cell.parentData! as TableCellParentData).offset.dx;
      if ((left + cell.size.width - point.dx).abs() <= 5) return cell;
    }
    return null;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    if (_divider(position) == null) return hitTestChildren(result, position: position);
    result.add(BoxHitTestEntry(this, position));
    return true;
  }

  void _hover(Offset point) => _highlight(_divider(point));

  void _highlight(RenderBox? cell) {
    if (_hot == cell) return;
    _hot = cell;
    markNeedsPaint();
  }

  void _release() {
    _held = null;
    markNeedsPaint();
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    super.handleEvent(event, entry);
    if (event is! PointerDownEvent || event.buttons != kPrimaryButton) return;
    final cell = _divider(event.localPosition);
    if (cell == null) return;
    _held = cell;
    _width = cell.size.width;
    _start = event.localPosition.dx;
    _drag.addPointer(event);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final cell = _held ?? _hot;
    final table = _table;
    if (cell == null || table == null || cell.parent != table) return;
    final edge = cell.localToGlobal(Offset(cell.size.width, 0), ancestor: this).dx;
    final top = table.localToGlobal(Offset.zero, ancestor: this).dy;
    final line = Rect.fromLTWH(edge - 1, top, 2, table.size.height).intersect(Offset.zero & size);
    if (!line.isEmpty) context.canvas.drawRect(line.shift(offset), Paint()..color = color);
  }

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }
}
