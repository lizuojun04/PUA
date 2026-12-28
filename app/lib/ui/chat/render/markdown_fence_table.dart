import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../theme/theme.dart';

class MarkdownFenceTable extends StatelessWidget {
  const MarkdownFenceTable({super.key, required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    // Construct literal cells so links, HTML and Markdown in TSV stay inert.
    MdTableRow row(String line, {bool header = false}) {
      final cells = line.split('\t').map((value) {
        final text = MdText(text: value);
        return MdTableCell(
          content: [
            header ? MdBold(children: [text]) : text,
          ],
        );
      });
      return MdTableRow(cells: cells.toList());
    }

    final lines = source.split('\n');
    final table = MdTable(
      aligns: const [],
      header: row(lines.first, header: true),
      rows: lines.skip(1).map(row).toList(),
    );
    final spans = PlusparseRenderer.renderDocument(
      context,
      MdDocument(children: [table]),
      GptMarkdownConfig(style: AppType.chatBody(context), autolink: false, blocksRenderDirectly: true),
    );
    return (spans.single as BlockWidgetSpan).bare!;
  }
}
