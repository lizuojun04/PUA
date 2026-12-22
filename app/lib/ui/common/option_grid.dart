import 'package:flutter/material.dart';

/// Equal columns for a set of peers. Picker sheets build only visible rows.
class OptionGrid extends StatelessWidget {
  const OptionGrid({super.key, required this.children, this.minWidth = 140}) : _count = null, itemBuilder = null;

  const OptionGrid.scrollable({
    super.key,
    required int itemCount,
    required IndexedWidgetBuilder this.itemBuilder,
    required this.minWidth,
  }) : _count = itemCount,
       children = const [];

  final List<Widget> children;
  final int? _count;
  int get itemCount => _count ?? children.length;
  final IndexedWidgetBuilder? itemBuilder;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();
    final border = BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5));
    final width = minWidth * MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / width).floor().clamp(1, itemCount);
        final rows = (itemCount / columns).ceil();
        Widget row(BuildContext context, int index) {
          final first = index * columns;
          return Table(
            border: TableBorder(verticalInside: border, bottom: index < rows - 1 ? border : BorderSide.none),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                children: [
                  for (var i = first; i < first + columns; i++)
                    if (i >= itemCount)
                      const SizedBox.shrink()
                    else if (itemBuilder case final build?)
                      build(context, i)
                    else
                      Padding(padding: const EdgeInsets.all(5), child: children[i]),
                ],
              ),
            ],
          );
        }

        if (itemBuilder != null) {
          return ListView.builder(shrinkWrap: true, padding: EdgeInsets.zero, itemCount: rows, itemBuilder: row);
        }
        return Column(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < rows; i++) row(context, i)]);
      },
    );
  }
}
