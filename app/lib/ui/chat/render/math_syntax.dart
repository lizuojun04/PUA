import 'package:flutter/foundation.dart';

const pendingMathLanguage = 'dsh-math-pending';

String normalizeMath(String source, {bool streaming = false}) {
  final dollar = source.lastIndexOf(r'$');
  final bracket = streaming ? source.lastIndexOf(r'\[') : -1;
  if (bracket < 0 && (dollar < 0 || source.indexOf(r'$') == dollar)) return source;
  return _MathScanner(source, streaming).run(bracket > dollar ? bracket : dollar);
}

@visibleForTesting
int inlineDollarCloser(String text, int open) {
  final n = text.length;
  if (open + 1 >= n) return -1;
  if (open > 0 && text.codeUnitAt(open - 1) == _dollar) return -1;
  final first = text.codeUnitAt(open + 1);
  if (first == _dollar || _isSpace(first)) return -1;
  var k = open + 1;
  while (k < n) {
    final c = text.codeUnitAt(k);
    if (c == _newline || c == _backtick) return -1;
    if (c == _backslash && k + 1 < n) {
      k += 2;
      continue;
    }
    if (c == _dollar) break;
    k += 1;
  }
  if (k >= n) return -1;
  if (k + 1 < n && text.codeUnitAt(k + 1) == _dollar) return -1;
  if (_isSpace(text.codeUnitAt(k - 1))) return -1;
  if (k + 1 < n && _isDigit(text.codeUnitAt(k + 1))) return -1;
  final body = text.substring(open + 1, k);
  if (_readsAsPrices(body)) return -1;
  return k;
}

final _whitespace = RegExp(r'\s');
final _mathChars = RegExp(r'[\\^_{}=+<>]');

bool _readsAsPrices(String body) {
  if (body.isEmpty || !_isDigit(body.codeUnitAt(0))) return false;
  if (!body.contains(_whitespace)) return false;
  return !body.contains(_mathChars);
}

class _MathScanner {
  _MathScanner(this.text, this.streaming);

  final String text;
  final bool streaming;
  final _out = StringBuffer();

  int get _n => text.length;

  String run(int lastOpener) {
    var i = 0;
    var copiedTo = 0;
    var lineStart = 0;
    var atLineStart = true;
    _Fence? fence;
    var paragraphEnd = -1;
    while (i <= lastOpener) {
      if (atLineStart) {
        atLineStart = false;
        lineStart = i;
        final lineEnd = _lineEnd(i);
        final line = text.substring(i, lineEnd);
        final open = fence;
        if (open != null) {
          if (open.closedBy(line)) fence = null;
          i = lineEnd < _n ? lineEnd + 1 : _n;
          atLineStart = true;
          continue;
        }
        final opens = _Fence.open(line);
        if (opens != null) {
          fence = opens;
          i = lineEnd < _n ? lineEnd + 1 : _n;
          atLineStart = true;
          continue;
        }
      }
      final c = text.codeUnitAt(i);
      if (c == _newline) {
        i += 1;
        atLineStart = true;
        continue;
      }
      if (c == _backtick) {
        if (i > paragraphEnd) paragraphEnd = _paragraphEnd(i);
        final end = _codeSpanEnd(i, paragraphEnd);
        i = end;
        continue;
      }
      if (c == _backslash && i + 1 < _n) {
        final next = text.codeUnitAt(i + 1);
        if (next == _openBracket && streaming && !text.contains(r'\]', i + 2)) {
          _out.write(text.substring(copiedTo, i));
          _pending(i, 2, lineStart);
          return _out.toString();
        }
        i += 2;
        if (next == _newline) atLineStart = true;
        continue;
      }
      if (c == _dollar) {
        if (i + 1 < _n && text.codeUnitAt(i + 1) == _dollar) {
          final end = _displayCloser(i + 2);
          if (end != -1) {
            _out
              ..write(text.substring(copiedTo, i))
              ..write(r'\[')
              ..write(text.substring(i + 2, end))
              ..write(r'\]');
            i = end + 2;
            copiedTo = i;
            continue;
          }
          if (streaming && _hasDisplayBody(i + 2)) {
            _out.write(text.substring(copiedTo, i));
            _pending(i, 2, lineStart);
            return _out.toString();
          }
          i += 2;
          continue;
        }
        final end = inlineDollarCloser(text, i);
        if (end != -1) {
          _out
            ..write(text.substring(copiedTo, i))
            ..write(r'\(')
            ..write(text.substring(i + 1, end))
            ..write(r'\)');
          i = end + 1;
          copiedTo = i;
          continue;
        }
      }
      i += 1;
    }
    if (copiedTo == 0) return text;
    _out.write(text.substring(copiedTo));
    return _out.toString();
  }

  int _lineEnd(int from) {
    final end = text.indexOf('\n', from);
    return end == -1 ? _n : end;
  }

  int _displayCloser(int from) {
    var end = text.indexOf(r'$$', from);
    while (end > 0 && text.codeUnitAt(end - 1) == _backslash) {
      end = text.indexOf(r'$$', end + 2);
    }
    if (end == -1) return -1;
    final body = text.substring(from, end);
    if (body.trim().isEmpty) return -1;
    for (final line in body.split('\n').skip(1)) {
      if (_Fence.open(line) != null) return -1;
    }
    return end;
  }

  bool _hasDisplayBody(int from) => text.substring(from).trim().isNotEmpty;

  int _paragraphEnd(int i) {
    final blank = _blankLine.allMatches(text, i).firstOrNull;
    return blank == null ? _n : blank.start;
  }

  static final _blankLine = RegExp(r'\n[ \t>]*\n');

  int _codeSpanEnd(int i, int limit) {
    var run = 0;
    while (i + run < _n && text.codeUnitAt(i + run) == _backtick) {
      run += 1;
    }
    var k = i + run;
    while (k < limit) {
      final close = text.indexOf('`', k);
      if (close == -1 || close >= limit) break;
      var len = 0;
      while (close + len < _n && text.codeUnitAt(close + len) == _backtick) {
        len += 1;
      }
      if (len == run) return close + len;
      k = close + len;
    }
    return i + run;
  }

  void _pending(int at, int length, int lineStart) {
    var prefixEnd = lineStart;
    while (prefixEnd < at && _isPrefixChar(text.codeUnitAt(prefixEnd))) {
      prefixEnd += 1;
    }
    final prefix = text.substring(lineStart, prefixEnd);
    final rest = text.substring(at + length);
    final fence = '`' * _fenceLength(rest);
    if (prefixEnd < at) _out.write('\n$prefix');
    _out
      ..write(fence)
      ..write(pendingMathLanguage)
      ..write('\n');
    final firstEnd = rest.indexOf('\n');
    final first = firstEnd == -1 ? rest : rest.substring(0, firstEnd);
    final after = firstEnd == -1 ? '' : rest.substring(firstEnd + 1);
    if (first.trim().isNotEmpty) {
      _out.write('$prefix${first.trimLeft()}');
      if (firstEnd != -1) _out.write('\n$after');
    } else {
      _out.write(after);
    }
  }

  static final _lineBackticks = RegExp(r'^[ \t>]*(`+)', multiLine: true);

  static int _fenceLength(String body) {
    var longest = 0;
    for (final match in _lineBackticks.allMatches(body)) {
      if (match.group(1)!.length > longest) longest = match.group(1)!.length;
    }
    return longest < 3 ? 3 : longest + 1;
  }
}

class _Fence {
  const _Fence(this.char, this.length);

  final int char;
  final int length;

  static final _opener = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*(`{3,}|~{3,})');
  static final _closer = RegExp(r'^[ \t]*(?:>[ \t]?)*[ \t]*(`+|~+)[ \t]*$');

  static _Fence? open(String line) {
    final match = _opener.firstMatch(line);
    if (match == null) return null;
    final run = match.group(1)!;
    if (run.codeUnitAt(0) == _backtick && line.indexOf('`', match.end) != -1) {
      return null;
    }
    return _Fence(run.codeUnitAt(0), run.length);
  }

  bool closedBy(String line) {
    final match = _closer.firstMatch(line);
    if (match == null) return false;
    final run = match.group(1)!;
    return run.codeUnitAt(0) == char && run.length >= length;
  }
}

const _dollar = 0x24;
const _backslash = 0x5C;
const _backtick = 0x60;
const _newline = 0x0A;
const _openBracket = 0x5B;

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0 || c == 0x3000;

bool _isPrefixChar(int c) => c == 0x20 || c == 0x09 || c == 0x3E ;
