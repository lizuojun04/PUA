// * `[label](https://exa` renders as the link it is becoming; a half-written

String repairStreamingMarkdown(String text, {String? cursor}) {
  if (text.isEmpty) return _placeCursor(text, cursor);
  return _repairWithScan(text, _BlockScan(text), cursor);
}

class StreamingMarkdownRepair {
  String _previous = '';
  var _offset = 0;
  var _prefix = _BlockScan.empty();

  String repair(String text, {String? cursor}) {
    if (!text.startsWith(_previous)) {
      _offset = 0;
      _prefix = _BlockScan.empty();
    }
    _previous = text;
    if (text.isEmpty) return _placeCursor(text, cursor);
    for (var end = text.indexOf('\n', _offset); end != -1; end = text.indexOf('\n', _offset)) {
      _prefix.addLine(text.substring(_offset, end), _offset);
      _offset = end + 1;
    }
    final scan = _BlockScan.copy(_prefix);
    if (_offset < text.length) scan.addLine(text.substring(_offset), _offset);
    if (scan.lastBlockStart > text.length) scan.lastBlockStart = text.length;
    return _repairWithScan(text, scan, cursor);
  }
}

String _repairWithScan(String text, _BlockScan scan, String? cursor) {
  if (scan.openFenceLine != null) {
    final opener = scan.openFenceLine!;
    return _placeCursor(text.indexOf('\n', opener) == -1 ? text.substring(0, opener).trimRight() : text, cursor);
  }
  final start = scan.lastBlockStart;
  final originalTail = text.substring(start);
  var tail = originalTail;
  final table = _unfinishedTableAt(tail);
  if (table != -1) tail = tail.substring(0, table).trimRight();
  tail = _dropPartialLastLine(tail);
  tail = _repairInline(tail);
  if (tail.trim().isEmpty) return _placeCursor(text.substring(0, start).trimRight(), cursor);
  if (identical(tail, originalTail)) return _placeCursor(text, cursor);
  return text.replaceRange(start, text.length, _placeCursor(tail, cursor));
}

class _BlockScan {
  _BlockScan.empty();

  _BlockScan.copy(_BlockScan other)
    : lastBlockStart = other.lastBlockStart,
      _openFenceLine = other._openFenceLine,
      _fenceChar = other._fenceChar,
      _fenceLength = other._fenceLength;

  _BlockScan(String text) {
    var offset = 0;
    final lines = text.split('\n');
    if (lines.length > 1 && lines.last.isEmpty) lines.removeLast();
    for (final line in lines) {
      addLine(line, offset);
      offset += line.length + 1;
    }
    if (lastBlockStart > text.length) lastBlockStart = text.length;
  }

  int lastBlockStart = 0;
  int? _openFenceLine;
  String? _fenceChar;
  int _fenceLength = 0;

  int? get openFenceLine => _fenceChar == null ? null : _openFenceLine;

  void addLine(String line, int offset) {
    final fence = _fence.firstMatch(line);
    if (_fenceChar != null) {
      final close = _fenceClose.firstMatch(line);
      if (close != null && close.group(1)![0] == _fenceChar && close.group(1)!.length >= _fenceLength) {
        _fenceChar = null;
        lastBlockStart = offset + line.length + 1;
      }
    } else if (fence != null) {
      _fenceChar = fence.group(1)![0];
      _fenceLength = fence.group(1)!.length;
      _openFenceLine = offset;
    } else if (line.trim().isEmpty || !_nonQuoteText.hasMatch(line)) {
      lastBlockStart = offset + line.length + 1;
    }
  }

  static final _nonQuoteText = RegExp(r'[^\s>]');
  static final _fence = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*(`{3,}|~{3,})(?!.*`)');
  static final _fenceClose = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*(`{3,}|~{3,})[ \t]*$');
}

final _tableRow = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*\|');
final _delimiterCell = RegExp(r'^\s*:?-+:?\s*$');

int _unfinishedTableAt(String tail) {
  if (!tail.contains('|')) return -1;
  final lines = tail.replaceFirst(RegExp(r'\n+$'), '').split('\n');
  var first = lines.length;
  while (first > 0 && _tableRow.hasMatch(lines[first - 1])) {
    first -= 1;
  }
  if (first == lines.length && first > 0 && RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*:?-').hasMatch(lines.last)) {
    first -= 1;
    while (first > 0 && _tableRow.hasMatch(lines[first - 1])) {
      first -= 1;
    }
  }
  if (first >= lines.length || !_tableRow.hasMatch(lines[first])) return -1;
  final offset = lines.take(first).fold<int>(0, (sum, line) => sum + line.length + 1);
  if (first + 1 >= lines.length) return offset;
  final header = _cells(lines[first]);
  final delimiter = _cells(lines[first + 1]);
  if (delimiter.length < header.length || !delimiter.every(_delimiterCell.hasMatch)) return offset;
  return -1;
}

List<String> _cells(String row) {
  var t = row.trim().replaceFirst(RegExp(r'^(?:>[ \t]?)*'), '').trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|') && !t.endsWith(r'\|')) t = t.substring(0, t.length - 1);
  if (t.trim().isEmpty) return const [];
  return t.split(RegExp(r'(?<!\\)\|'));
}

final _partialLine = RegExp(
  r'^[ \t]*(?:>[ \t]?)*[ \t]*(?:#{1,6}|[-*+]|\d{1,9}[.)]|=+|-{2}|_{1,2}|\*{2}|`{1,2}|~{1,2}|>|\${1,2})?[ \t]*$',
);

String _dropPartialLastLine(String tail) {
  final cut = tail.lastIndexOf('\n');
  final last = tail.substring(cut + 1);
  if (last.isEmpty || !_partialLine.hasMatch(last)) return tail;
  return cut == -1 ? '' : tail.substring(0, cut);
}

class _Opener {
  _Opener(this.marker, this.at);

  final String marker;
  final int at;
}

class _InlineScan {
  _InlineScan(this.text) {
    final n = text.length;
    final brackets = <int>[];
    var i = 0;
    while (i < n) {
      final c = text.codeUnitAt(i);
      if (c == _backslash && i + 1 < n) {
        final next = text.codeUnitAt(i + 1);
        if (next == _openParen || next == _openBracket) {
          final close = text.indexOf(next == _openParen ? r'\)' : r'\]', i + 2);
          if (close == -1) break;
          i = close + 2;
          continue;
        }
        i += 2;
        continue;
      }
      if (c == _backtick) {
        var run = 0;
        while (i + run < n && text.codeUnitAt(i + run) == _backtick) {
          run += 1;
        }
        final close = _closingRun(text, i + run, run);
        if (close == -1) {
          openCode = i;
          codeRun = run;
          break;
        }
        i = close + run;
        continue;
      }
      if (c == _asterisk || c == _underscore || c == _tilde) {
        i = _delimiterRun(i, String.fromCharCode(c));
        continue;
      }
      if (c == _openBracket) {
        brackets.add(i);
      } else if (c == _closeBracket && brackets.isNotEmpty) {
        final label = brackets.removeLast();
        if (i + 1 < n && text.codeUnitAt(i + 1) == _openParen) {
          final close = _linkTargetEnd.allMatches(text, i + 2).firstOrNull?.start ?? -1;
          if (close == -1 || text[close] == '\n') {
            if (label > 0 && text[label - 1] == '!') {
              openImage = label - 1;
            } else {
              openLinkTarget = i + 1;
            }
            break;
          }
          i = close + 1;
          continue;
        }
      }
      i += 1;
    }
    for (final b in brackets) {
      if (b > 0 && text[b - 1] == '!') {
        openImage = openImage == null || b - 1 < openImage! ? b - 1 : openImage;
      }
    }
  }

  static const _backslash = 0x5c;
  static const _backtick = 0x60;
  static const _asterisk = 0x2a;
  static const _underscore = 0x5f;
  static const _tilde = 0x7e;
  static const _openParen = 0x28;
  static const _openBracket = 0x5b;
  static const _closeBracket = 0x5d;

  final String text;
  late final int _trimmedEnd = text.trimRight().length;
  final openers = <_Opener>[];
  int? openCode;
  int codeRun = 0;
  int? openLinkTarget;
  int? openImage;

  static final _linkTargetEnd = RegExp(r'[)\n]');

  int? dangling;

  int _delimiterRun(int i, String c) {
    final n = text.length;
    var run = 0;
    while (i + run < n && text[i + run] == c) {
      run += 1;
    }
    final before = i == 0 ? '\n' : text[i - 1];
    final after = i + run < n ? text[i + run] : '\n';
    final leftFlanking = !_isSpace(after) && (!_isPunct(after) || _isSpace(before) || _isPunct(before));
    final rightFlanking = !_isSpace(before) && (!_isPunct(before) || _isSpace(after) || _isPunct(after));
    var canOpen = leftFlanking;
    var canClose = rightFlanking;
    if (c == '_') {
      canOpen = leftFlanking && (!rightFlanking || _isPunct(before));
      canClose = rightFlanking && (!leftFlanking || _isPunct(after));
    }
    final markers = switch ((c, run)) {
      ('~', 2) => ['~~'],
      ('~', _) => const <String>[],
      (_, 1) => [c],
      (_, 2) => [c * 2],
      (_, 3) => [c * 2, c],
      _ => const <String>[],
    };
    var used = false;
    for (final marker in markers) {
      final open = canClose ? openers.lastIndexWhere((o) => o.marker == marker) : -1;
      if (open != -1) {
        openers.removeRange(open, openers.length);
        used = true;
      } else if (canOpen) {
        openers.add(_Opener(marker, i + (marker.length < run && marker.length == 1 ? run - 1 : 0)));
        used = true;
      }
    }
    if (!used && i + run >= _trimmedEnd) dangling = i;
    return i + run;
  }

  int get cut {
    var at = text.length;
    final loose = dangling;
    if (loose != null) at = loose;
    final image = openImage;
    if (image != null && image < at) at = image;
    final code = openCode;
    if (code != null && code < at && text.substring(code + codeRun).trim().isEmpty) at = code;
    final scanned = code ?? openLinkTarget ?? at;
    final tag = RegExp(r'<[A-Za-z/!][^<>\n]*$').firstMatch(text.substring(0, scanned < at ? scanned : at));
    if (tag != null && tag.start < at) at = tag.start;
    for (final opener in openers) {
      if (opener.at < at && text.substring(opener.at + opener.marker.length, at).trim().isEmpty) {
        at = opener.at;
        break;
      }
    }
    return at;
  }
}

final _inlineRepairMarker = RegExp(r'[`*_~\[<]');

String _repairInline(String tail) {
  if (!_inlineRepairMarker.hasMatch(tail)) return tail;
  var text = tail;
  var scan = _InlineScan(text);
  for (var guard = 0; guard < 8; guard++) {
    final cut = scan.cut;
    if (cut >= text.length) break;
    text = text.substring(0, cut).trimRight();
    scan = _InlineScan(text);
  }
  final link = scan.openLinkTarget;
  if (link != null) {
    text = '${text.substring(0, link)}(#)';
  }
  final code = scan.openCode;
  if (code == null && scan.openers.isEmpty) return text;
  final out = StringBuffer(text.trimRight());
  if (code != null) out.write('`' * scan.codeRun);
  for (final opener in scan.openers.reversed) {
    out.write(opener.marker);
  }
  return out.toString();
}

int _closingRun(String text, int from, int run) {
  var k = from;
  while (true) {
    final close = text.indexOf('`', k);
    if (close == -1) return -1;
    var len = 0;
    while (close + len < text.length && text[close + len] == '`') {
      len += 1;
    }
    if (len == run) return close;
    k = close + len;
  }
}

bool _isSpace(String c) => c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ' ' || c == '　';

bool _isPunct(String c) {
  final unit = c.codeUnitAt(0);
  if (unit < 0x80) return RegExp(r'[!-/:-@\[-`{-~]').hasMatch(c);
  return (unit >= 0x3000 && unit <= 0x303F) || (unit >= 0xFF00 && unit <= 0xFF65) || unit == 0x2014 || unit == 0x2026;
}

String _placeCursor(String text, String? cursor) {
  if (cursor == null) return text;
  final last = text.substring(text.lastIndexOf('\n') + 1).trim();
  if (_fenceLine.hasMatch(last) || last.endsWith(r'\]')) {
    return '$text\n$cursor';
  }
  if (last.length > 1 && last.startsWith('|') && last.endsWith('|')) {
    final pipe = text.lastIndexOf('|');
    final before = last.substring(0, last.length - 1);
    final pad = before.length - before.trimRight().length;
    return text.replaceRange(pipe - pad, pipe, ' $cursor ');
  }
  return '$text$cursor';
}

final _fenceLine = RegExp(r'^(?:>\s*)*(?:`{3,}|~{3,})\s*$');
