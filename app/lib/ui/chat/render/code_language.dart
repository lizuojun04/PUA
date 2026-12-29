import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/theme.dart';

typedef _Mark = ({String glyph, Color color});

Map<String, _Mark>? _loadedMarks;
final _marks = rootBundle.loadString('assets/code-icons.txt').then((source) {
  final marks = <String, _Mark>{};
  for (final line in source.trim().split('\n')) {
    final [glyph, rgb, ...aliases] = line.split(' ');
    final mark = (glyph: glyph, color: Color(0xff000000 | int.parse(rgb, radix: 16)));
    for (final alias in aliases) {
      marks[alias] = mark;
    }
  }
  return _loadedMarks = marks;
});

class CodeLanguage extends StatelessWidget {
  const CodeLanguage(this.label, {super.key, required this.style, required this.background});

  static Future<void> preload() async {
    await _marks;
  }

  final String label;
  final TextStyle style;
  final Color background;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _marks,
    initialData: _loadedMarks,
    builder: (context, snapshot) {
      final marks = snapshot.data;
      final key = label.toLowerCase().split(RegExp(r'\s+')).first;
      final theme = Theme.of(context);
      final custom = theme.clientStyle.icons?.code[key];
      final mark = custom ?? marks?[key] ?? marks?['text'];
      final colors = theme.colorScheme;
      final surface = Color.alphaBlend(background, colors.surface);
      final ink = mark?.color ?? colors.onSurfaceVariant;
      final color = custom != null || contrastRatio(ink, surface) >= 4.5
          ? ink
          : Color.lerp(ink, colors.onSurface, 0.55)!;
      return Row(
        children: [
          SizedBox(
            width: 20,
            child: custom != null
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: ClientGlyph(custom.glyph, size: 16, color: color),
                  )
                : Text(
                    mark?.glyph ?? '',
                    style: TextStyle(fontFamily: AppType.symbols, fontSize: 16, color: color),
                  ),
          ),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: color),
            ),
          ),
        ],
      );
    },
  );
}
