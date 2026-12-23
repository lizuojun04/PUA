import '../diagnostics/secret_mask.dart' show maskSecrets;

const redactMark = '•';

final _home = RegExp(r'(?<![\w.~-])(/home|/Users)/([A-Za-z0-9._-]+)(?=/|\b)');
final _winHome = RegExp(r'(?<![\w])([A-Za-z]):\\Users\\([^\\/\s"<>|:*?]+)', caseSensitive: false);
final _appData = RegExp(r'/data/(?:user/\d+|data)/[A-Za-z0-9._]+(?=/|\b)');

final _assignment = RegExp(
  r'''(?<![A-Za-z0-9])((?:[A-Za-z0-9]+[_-])*(?:api[_-]?key|apikey|secret|token|password|passwd|access[_-]?key|private[_-]?key|auth[_-]?token|client[_-]?secret)"?'?)(\s*[:=]\s*["']?)([^\s"',;)}]{6,})''',
  caseSensitive: false,
);

final _placeholder = RegExp(r'^(?:\$|<|\{|\*|•|%|xxx)', caseSensitive: false);

final _authorization = RegExp(
  r'''(\b(?:proxy-)?authorization["']?\s*[:=]\s*["']?(?:Bearer|Basic)\s+)([A-Za-z0-9._~+/=-]+)''',
  caseSensitive: false,
);

String redactText(String text) {
  if (text.isEmpty) return text;
  var out = text.replaceAllMapped(_authorization, (m) => '${m[1]}${redactMark * 6}');
  out = maskSecrets(out, mark: redactMark);
  out = out.replaceAllMapped(_assignment, (m) {
    final value = m.group(3)!;
    if (_placeholder.hasMatch(value)) return m.group(0)!;
    final keep = value.length > 12 ? 4 : 0;
    return '${m.group(1)}${m.group(2)}${value.substring(0, keep)}${redactMark * 6}';
  });
  return redactPaths(out);
}

String redactPaths(String text) {
  if (!text.contains('/') && !text.contains(r'\')) return text;
  return text
      .replaceAllMapped(_home, (_) => '~')
      .replaceAllMapped(_winHome, (_) => '~')
      .replaceAllMapped(_appData, (_) => '…');
}

final _image = RegExp(r'!\[([^\]\n]*)\]\((?:[^()\s]|\([^()\s]*\))+(?:\s+"[^"\n]*")?\)');
final _fence = RegExp(r'^\s{0,3}(`{3,}|~{3,})');

int _indentWidth(String line) {
  var width = 0;
  for (final unit in line.codeUnits) {
    if (unit == 0x20) {
      width++;
    } else if (unit == 0x09) {
      width += 4 - width % 4;
    } else {
      break;
    }
  }
  return width;
}

String markdownWithoutImages(String markdown) {
  if (!markdown.contains('![')) return markdown;
  final out = <String>[];
  RegExp? fence;
  var maxFenceIndent = 3;
  for (final line in markdown.split('\n')) {
    if (fence != null) {
      if (fence.hasMatch(line.trim()) && _indentWidth(line) <= maxFenceIndent) fence = null;
      out.add(line);
      continue;
    }
    final open = _fence.firstMatch(line);
    if (open != null && (open.group(1)![0] == '~' || line.indexOf('`', open.end) == -1)) {
      final mark = open.group(1)!;
      final indent = _indentWidth(line);
      maxFenceIndent = indent > 3 ? indent : 3;
      fence = RegExp('^${mark[0]}{${mark.length},}\$');
      out.add(line);
      continue;
    }
    out.add(
      line.replaceAllMapped(_image, (m) {
        final alt = m.group(1)!.trim();
        return alt.isEmpty ? '' : '〔$alt〕';
      }),
    );
  }
  return out.join('\n');
}

Object? redactJson(Object? value, {int maxChars = 2000}) => switch (value) {
  final String s => cutText(redactText(s), maxChars).text,
  final List<Object?> list => [for (final v in list.take(200)) redactJson(v, maxChars: maxChars)],
  final Map<Object?, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries.take(200)) '$key': redactJson(value, maxChars: maxChars),
  },
  _ => value,
};

({String text, int omitted}) cutText(String text, int max) {
  if (text.length <= max) return (text: text, omitted: 0);
  final head = (max * 0.6).round();
  final tail = max - head;
  var a = head;
  var b = text.length - tail;
  if (a > 0 && _isHigh(text.codeUnitAt(a - 1))) a--;
  if (b < text.length && _isLow(text.codeUnitAt(b))) b++;
  return (text: '${text.substring(0, a)}\n…\n${text.substring(b)}', omitted: b - a);
}

bool _isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;
bool _isLow(int c) => c >= 0xDC00 && c <= 0xDFFF;
