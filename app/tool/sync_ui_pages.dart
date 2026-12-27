import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui_config/ui_config_schema.dart';

void main() {
  final file = File.fromUri(Platform.script.resolve('../assets/skills/pua-ui/schema.json'));
  final source = file.readAsStringSync();
  final schema = jsonDecode(source) as Map;
  final pages = schema[r'$defs']['page']['enum'] as List;
  if (jsonEncode(pages) == jsonEncode(UiSchema.pages)) return;

  final start = source.indexOf('[', source.indexOf('"enum"', source.indexOf('"page": {')));
  final end = source.indexOf(']', start);
  final rows = <String>[];
  for (final page in UiSchema.pages) {
    final value = jsonEncode(page);
    if (rows.isEmpty || rows.last.length + value.length > 100) {
      rows.add(value);
    } else {
      rows.last += ', $value';
    }
  }
  final next = source.replaceRange(start + 1, end, '\n        ${rows.join(',\n        ')}\n      ');
  schema[r'$defs']['page']['enum'] = UiSchema.pages;
  if (jsonEncode(jsonDecode(next)) != jsonEncode(schema)) throw StateError('Unexpected UI schema format');
  file.writeAsStringSync(next);
}
