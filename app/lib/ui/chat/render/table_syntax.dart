String prepareTables(String source) {
  if (!_mayHaveTable(source)) return source;
  final lines = source.split('\n');
  final headers = _headerRows(lines).toList();
  if (headers.isEmpty) return source;
  var protected = false;
  for (final header in headers) {
    for (var i = header; i < lines.length && lines[i].contains('|'); i++) {
      final line = _protectMath(lines[i]);
      if (line != lines[i]) {
        lines[i] = line;
        protected = true;
      }
    }
  }
  final breaks = _breaksBeforeHeaders(lines, headers);
  final bolded = _boldHeaders(lines, headers, breaks);
  _insertBreaks(lines, breaks);
  return protected || bolded || breaks.isNotEmpty ? lines.join('\n') : source;
}

// Keep TeX delimiters out of the Markdown cell splitter, including in headers.
// Restore them before parsing, previewing or copying the original formula.
const _mathPipe = '\u{f0000}';
final _mathOrCode = RegExp(r'(\x60+).*?\1|\\\(.+?\\\)|\\\[.+?\\\]');

String _protectMath(String row) {
  if (!row.contains(r'\')) return row;
  return row.replaceAllMapped(_mathOrCode, (match) {
    final value = match[0]!;
    return match[1] == null ? value.replaceAll('|', _mathPipe) : value;
  });
}

String tableFormulaSource(String tex) => tex.replaceAll(_mathPipe, '|');

bool _mayHaveTable(String source) => source.contains('|') && source.contains('-');

String boldTableHeaders(String source) {
  if (!_mayHaveTable(source)) return source;
  final lines = source.split('\n');
  return _boldHeaders(lines, _headerRows(lines), const {}) ? lines.join('\n') : source;
}

Iterable<int> _headerRows(List<String> lines) sync* {
  String? fence;
  for (var i = 0; i + 1 < lines.length; i++) {
    final line = lines[i];
    if (fence != null) {
      final close = _fenceClose.firstMatch(line)?.group(1);
      if (close != null && close[0] == fence[0] && close.length >= fence.length) fence = null;
      continue;
    }
    final marker = _fence.firstMatch(line)?.group(1);
    if (marker != null) {
      fence = marker;
      continue;
    }
    if (line.contains('|') && _isDelimiterRow(lines[i + 1], line)) yield i;
  }
}

bool _boldHeaders(List<String> lines, Iterable<int> headers, Set<int> breaks) {
  var changed = false;
  var delimiter = -1;
  for (final i in headers) {
    if (i == delimiter || breaks.contains(i + 1)) continue;
    delimiter = i + 1;
    final bolded = _boldRow(lines[i]);
    if (bolded != lines[i]) {
      lines[i] = bolded;
      changed = true;
    }
  }
  return changed;
}

final _fence = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*(`{3,}|~{3,})');
final _fenceClose = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*(`{3,}|~{3,})[ \t]*$');
final _delimiterCell = RegExp(r'^\s*:?-+:?\s*$');
final _nonDelimiter = RegExp(r'[^\s:|-]');
final _pipe = RegExp(r'(?<!\\)\|');
final _leadingQuotes = RegExp(r'^(?:>[ \t]?)*');
final _quoteLinePrefix = RegExp(r'^[ \t]*(?:>[ \t]?)+');
final _optionalQuotePrefix = RegExp(r'^[ \t]*(?:>[ \t]?)*');

String _unquoted(String line) => line.trim().replaceFirst(_leadingQuotes, '').trim();

bool _isDelimiterRow(String line, String header) {
  if (!line.contains('-')) return false;
  final t = _unquoted(line);
  if (_nonDelimiter.hasMatch(t)) return false;
  final cells = _cellsOf(t);
  return cells.length == _cellsOf(_protectMath(_unquoted(header))).length && cells.every(_delimiterCell.hasMatch);
}

List<String> _cellsOf(String row) {
  var t = row;
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|') && !t.endsWith(r'\|')) t = t.substring(0, t.length - 1);
  return t.split(_pipe);
}

String blankLineBeforeTables(String source) {
  if (!_mayHaveTable(source)) return source;
  final lines = source.split('\n');
  final breaks = _breaksBeforeHeaders(lines, _headerRows(lines));
  if (breaks.isEmpty) return source;
  _insertBreaks(lines, breaks);
  return lines.join('\n');
}

Set<int> _breaksBeforeHeaders(List<String> lines, Iterable<int> headers) => {
  for (final i in headers)
    if (i > 0 && _needsBreakAbove(lines[i - 1], lines[i])) i,
};

void _insertBreaks(List<String> lines, Set<int> breaks) {
  for (final i in breaks) {
    final line = lines[i];
    lines[i] = '${_quotePrefix(line)}\n$line';
  }
}

bool _needsBreakAbove(String? previous, String line) {
  if (previous == null || previous.trim().isEmpty) return false;
  if (line.startsWith(' ') || line.startsWith('\t')) return false;
  final quoted = _quotePrefix(line).isNotEmpty;
  if (quoted && _quotePrefix(previous).isEmpty) return false;
  final body = _unquoted(previous).trimRight();
  if (body.isEmpty) return false;
  return !_blockLine.hasMatch(body);
}

String _quotePrefix(String line) => _quoteLinePrefix.firstMatch(line)?.group(0)?.trimRight() ?? '';

final _blockLine = RegExp(
  r'^(?:#{1,6}(?:[ \t]|$)'
  r'|(?:[-*+]|\d{1,9}[.)])(?:[ \t]|$)'
  r'|(?:-{3,}|\*{3,}|_{3,})[ \t]*$'
  r'|(?:`{3,}|~{3,}))',
);

String _boldRow(String line) {
  final prefix = _optionalQuotePrefix.firstMatch(line)!.group(0)!;
  final body = line.substring(prefix.length);
  final parts = body.split(_pipe);
  for (var i = 0; i < parts.length; i++) {
    final cell = parts[i];
    final text = cell.trim();
    if (text.isEmpty || text.contains('*') || text.contains('_')) continue;
    final start = cell.indexOf(text);
    parts[i] = '${cell.substring(0, start)}**$text**${cell.substring(start + text.length)}';
  }
  return prefix + parts.join('|');
}
