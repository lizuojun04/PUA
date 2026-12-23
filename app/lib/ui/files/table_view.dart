import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/sheet_files.dart';
import '../theme/theme.dart';

String columnLetters(int index) {
  var n = index + 1;
  final out = StringBuffer();
  final letters = <int>[];
  while (n > 0) {
    final r = (n - 1) % 26;
    letters.add(0x41 + r);
    n = (n - 1) ~/ 26;
  }
  for (final c in letters.reversed) {
    out.writeCharCode(c);
  }
  return out.toString();
}

final _numeric = RegExp(r'^[-+]?(\d{1,3}(,\d{3})+|\d+)?(\.\d+)?%?$');

bool isNumericCell(String text) => text.isNotEmpty && text != '.' && _numeric.hasMatch(text.trim());

class SheetTable extends StatefulWidget {
  const SheetTable({super.key, required this.grid, this.maxColumns = 200});

  final SheetGrid grid;

  final int maxColumns;

  static const rowHeight = 36.0;
  static const cellInset = 12.0;
  static const minColumn = 56.0;
  static const maxColumn = 280.0;

  @override
  State<SheetTable> createState() => _SheetTableState();
}

class _SheetTableState extends State<SheetTable> {
  final _bodyH = ScrollController();
  final _gutterV = ScrollController();
  final _bodyV = ScrollController();

  List<double>? _widths;
  double? _gutter;
  TextScaler? _scaler;
  (int row, int col)? _selected;

  @override
  void initState() {
    super.initState();
    _bodyV.addListener(() {
      if (_gutterV.hasClients && _gutterV.offset != _bodyV.offset) {
        _gutterV.jumpTo(_bodyV.offset);
      }
    });
  }

  @override
  void didUpdateWidget(SheetTable old) {
    super.didUpdateWidget(old);
    if (!identical(old.grid, widget.grid) || old.maxColumns != widget.maxColumns) {
      _widths = null;
      _selected = null;
    }
  }

  @override
  void dispose() {
    _bodyH.dispose();
    _gutterV.dispose();
    _bodyV.dispose();
    super.dispose();
  }

  int get _columns => math.min(widget.grid.columns, widget.maxColumns);

  TextStyle _cellStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium!.copyWith(fontSize: 13.5, height: 1.3);

  void _measure(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    if (_widths != null && _scaler == scaler) return;
    _scaler = scaler;
    final style = _cellStyle(context);
    final bold = style.copyWith(fontWeight: FontWeight.w600);
    final rows = widget.grid.rows;
    final sample = math.min(rows.length, 120);
    final painter = TextPainter(textDirection: TextDirection.ltr, maxLines: 1, textScaler: scaler);
    final widths = List<double>.filled(_columns, SheetTable.minColumn);
    for (var c = 0; c < widths.length; c++) {
      var widest = 0.0;
      for (var r = 0; r < sample; r++) {
        final row = rows[r];
        final text = c < row.length ? row[c] : '';
        if (text.isEmpty) continue;
        painter.text = TextSpan(text: text.length > 60 ? text.substring(0, 60) : text, style: r == 0 ? bold : style);
        painter.layout();
        widest = math.max(widest, painter.width);
      }
      widths[c] = (widest + SheetTable.cellInset * 2 + 1).clamp(SheetTable.minColumn, SheetTable.maxColumn);
    }
    painter.text = TextSpan(
      text: '${math.max(rows.length, 1)}',
      style: AppType.tabular(Theme.of(context).textTheme.bodySmall!),
    );
    painter.layout();
    _gutter = math.max(36, painter.width + 20);
    painter.dispose();
    _widths = widths;
  }

  @override
  Widget build(BuildContext context) {
    _measure(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final widths = _widths!;
    final gutter = _gutter!;
    final total = widths.fold(0.0, (a, b) => a + b);
    final rows = widget.grid.rows;
    final body = rows.length > 1 ? rows.length - 1 : 0;
    final line = scheme.outlineVariant.withValues(alpha: dark ? 0.35 : 0.55);
    final headerFill = dark ? Colors.white.withValues(alpha: 0.06) : scheme.onSurface.withValues(alpha: 0.04);
    final style = _cellStyle(context);
    final numberStyle = AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary));

    Widget cell(int r, int c, {bool header = false}) {
      final row = rows[r];
      final text = c < row.length ? row[c] : '';
      final numeric = !header && isNumericCell(text);
      final selected = _selected == (r, c);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Feel.tick();
          setState(() => _selected = selected ? null : (r, c));
        },
        child: Container(
          width: widths[c],
          height: SheetTable.rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: SheetTable.cellInset),
          alignment: numeric ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: selected ? scheme.primary.withValues(alpha: 0.10) : null,
            border: Border(
              right: BorderSide(color: line, width: 0.5),
              bottom: BorderSide(color: line, width: 0.5),
            ),
          ),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: header
                ? style.copyWith(fontWeight: FontWeight.w600)
                : numeric
                ? AppType.tabular(style)
                : style,
          ),
        ),
      );
    }

    Widget numberCell(String label, {Color? fill}) => Container(
      width: gutter,
      height: SheetTable.rowHeight,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        border: Border(
          right: BorderSide(color: line, width: 0.5),
          bottom: BorderSide(color: line, width: 0.5),
        ),
      ),
      child: Text(label, maxLines: 1, style: numberStyle),
    );

    Widget heading(int c) => Stack(
      children: [
        cell(0, c, header: true),
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: SheetTable.cellInset,
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              key: ValueKey('sheet-resize-$c'),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: (event) {
                setState(() => widths[c] = math.max(SheetTable.minColumn, widths[c] + event.delta.dx));
              },
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(width: 2, height: 16, color: scheme.outline),
              ),
            ),
          ),
        ),
      ],
    );

    final behavior = ScrollConfiguration.of(context);
    final table = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: gutter,
          child: Column(
            children: [
              numberCell('1', fill: headerFill),
              Expanded(
                child: ListView.builder(
                  controller: _gutterV,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemExtent: SheetTable.rowHeight,
                  itemCount: body,
                  itemBuilder: (context, i) => numberCell('${i + 2}', fill: headerFill),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ScrollConfiguration(
            behavior: behavior.copyWith(
              scrollbars: false,
              dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
            ),
            child: Scrollbar(
              controller: _bodyV,
              notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
              child: Scrollbar(
                controller: _bodyH,
                thumbVisibility: isDesktop,
                interactive: true,
                thickness: isDesktop ? 9 : null,
                notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                child: SingleChildScrollView(
                  controller: _bodyH,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: total,
                    child: Column(
                      children: [
                        if (rows.isNotEmpty)
                          ColoredBox(
                            color: headerFill,
                            child: Row(children: [for (var c = 0; c < widths.length; c++) heading(c)]),
                          ),
                        Expanded(
                          child: ListView.builder(
                            controller: _bodyV,
                            padding: EdgeInsets.zero,
                            itemExtent: SheetTable.rowHeight,
                            itemCount: body,
                            itemBuilder: (context, i) =>
                                Row(children: [for (var c = 0; c < widths.length; c++) cell(i + 1, c)]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    final selected = _selected;
    final picked = selected == null
        ? null
        : (selected.$2 < rows[selected.$1].length ? rows[selected.$1][selected.$2] : '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: table),
        if (selected != null) _CellBar(label: '${columnLetters(selected.$2)}${selected.$1 + 1}', text: picked ?? ''),
      ],
    );
  }
}

class _CellBar extends StatelessWidget {
  const _CellBar({required this.label, required this.text});

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6), width: 0.5)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, maxHeight: 132),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 48,
                child: Text(label, style: AppType.monoLabel(color: dsh.textTertiary)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: SelectableText(
                    text.isEmpty ? l10n.botsEmptyCell : text,
                    style: theme.textTheme.bodyMedium?.copyWith(color: text.isEmpty ? dsh.textTertiary : null),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
