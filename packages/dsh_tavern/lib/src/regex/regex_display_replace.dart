import 'regex_types.dart';

final captureReferencePattern = RegExp(r'\$(\d+)|\$<([^>]+)>');

const _elseMarker = '\u0000\u001fELSE\u001f\u0000';
final _macroAngleNames = RegExp(r'<(USER|BOT|CHAR|GROUP|CHARIFNOTGROUP)>', caseSensitive: false);
final _macroEscapedBraces = RegExp(r'\\([{}])');

bool hasDisplayMacroSyntax(String text) {
  if (text.contains('{{') || text.contains(_elseMarker)) return true;
  if (text.contains(r'\') && _macroEscapedBraces.hasMatch(text)) return true;
  if (text.contains('<') && _macroAngleNames.hasMatch(text)) return true;
  return false;
}

bool regexValueTruthy(Object? value) {
  if (value == null || value == false || value == '') return false;
  if (value is num) return value != 0 && !value.isNaN;
  return true;
}

final class RegexNamedGroups {
  const RegexNamedGroups();
}

final class RegexDisplayLimit implements Exception {
  const RegexDisplayLimit(this.code, this.message);
  final String code;
  final String message;
}

final class RegexBoundedText {
  RegexBoundedText(this.maximum);
  final int maximum;
  final _buffer = StringBuffer();
  var _bytes = 0;
  int? _lastUnit;

  void add(String text) {
    if (text.isEmpty) {
      return;
    }
    final previous = _lastUnit;
    final first = text.codeUnitAt(0);
    final joinsPair =
        previous != null && previous >= 0xd800 && previous <= 0xdbff && first >= 0xdc00 && first <= 0xdfff;
    final correction = joinsPair ? 2 : 0;
    final size = regexUtf8Length(text, stopAfter: maximum - _bytes + correction) - correction;
    if (_bytes + size > maximum) {
      throw const RegexDisplayLimit('output-limit', '规则输出超过保护上限，保留前一条规则的文本。');
    }
    _bytes += size;
    _buffer.write(text);
    _lastUnit = text.codeUnitAt(text.length - 1);
  }

  @override
  String toString() => _buffer.toString();
}

Object? regexMatchCapture(RegExpMatch match, String input, Match reference) {
  final number = reference[1];
  if (number != null) {
    final index = int.tryParse(number);
    if (index == null) return null;
    if (index <= match.groupCount) return match[index];
    if (index == match.groupCount + 1) return match.start;
    if (index == match.groupCount + 2) return input;
    if (index == match.groupCount + 3 && match.groupNames.isNotEmpty) return const RegexNamedGroups();
    return null;
  }
  final name = reference[2]!;
  return match.groupNames.contains(name) ? match.namedGroup(name) : null;
}

String replacePureDisplayTemplate({
  required String scriptName,
  required String template,
  required int templateBytes,
  required List<String> trimStrings,
  required RegExpMatch match,
  required String input,
  required int maximum,
}) {
  final output = RegexBoundedText(templateBytes > maximum ? templateBytes : maximum);
  var offset = 0;
  for (final reference in captureReferencePattern.allMatches(template)) {
    output.add(template.substring(offset, reference.start));
    final value = regexMatchCapture(match, input, reference);
    if (regexValueTruthy(value)) {
      var filtered = value;
      for (final trim in trimStrings) {
        if (filtered is! String) {
          throw StateError('ST regex $scriptName: ${reference[0]} is not a string capture and cannot be trimmed');
        }
        filtered = filtered.replaceAll(trim, '');
      }
      if (filtered is String) {
        output.add(filtered);
      } else if (filtered is num) {
        output.add(filtered.toString());
      } else {
        throw StateError('ST regex $scriptName: ${reference[0]} resolves to the named-groups object');
      }
    }
    offset = reference.end;
  }
  output.add(template.substring(offset));
  return output.toString();
}
