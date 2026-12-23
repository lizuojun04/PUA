import '../../../l10n/l10n.dart';
import 'dsh_ui_model.dart';

String? dshUiCsv(DshUiNode node) {
  final List<List<String>>? rows = switch (node) {
    DshUiTable(:final columns, :final rows) => [
      [for (final c in columns) _text(c.label)],
      for (final row in rows) [for (final cell in row) _text(cell)],
    ],
    DshUiChart(:final heatmap?) => [
      ['', for (final c in heatmap.columns) _text(c)],
      for (final (i, label) in heatmap.rows.indexed) [_text(label), for (final v in heatmap.values[i]) _number(v)],
    ],
    DshUiChart(:final categories, :final series) when categories.isNotEmpty && series.any((s) => s.values.isNotEmpty) =>
      [
        ['', for (final (i, s) in series.indexed) _text(s.name ?? appL10n.viewChartSeries(i + 1))],
        for (final (i, category) in categories.indexed) [_text(category), for (final s in series) _number(s.values[i])],
      ],
    _ => null,
  };
  return rows?.map((row) => row.map(_field).join(',')).join('\n');
}

String _number(double? value) => switch (value) {
  null => '',
  final v when v == v.truncateToDouble() && v.abs() < 1e15 => v.toInt().toString(),
  final v => v.toString(),
};

String _text(String text) => _formulaStart.hasMatch(text) && !_signedNumber.hasMatch(text) ? "'$text" : text;

final _formulaStart = RegExp(r'^[=+\-@\t\r]');
final _signedNumber = RegExp(r'^[+-](?:(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?%?$');

final _needsQuotes = RegExp(r'[",\r\n]');

String _field(String text) => _needsQuotes.hasMatch(text) ? '"${text.replaceAll('"', '""')}"' : text;
