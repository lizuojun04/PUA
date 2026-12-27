import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

const _skillDir = 'assets/skills/pua-visual';
const _kotlin = 'android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/GuestSetup.kt';

final _card = RegExp(r'^```dsh-ui\r?\n([\s\S]*?)\r?\n```\s*$', multiLine: true);

Future<String> _readAsset(String key) => File(key).readAsString();

int _expectCleanCards(String text, String where) {
  var count = 0;
  for (final match in _card.allMatches(text)) {
    count++;
    final source = match.group(1)!;
    final at = '$where, card $count';
    final parsed = parseDshUi(source);
    expect(parsed, isA<DshUiParsed>(), reason: '$at: $parsed');
    final view = (parsed as DshUiParsed).view;
    expect(view.issues, isEmpty, reason: '$at: ${view.issues}');
    expect(view.nodes.whereType<DshUiPlaceholder>(), isEmpty, reason: at);
    expect(view.truncated, isFalse, reason: at);
    final limit = view.live == null ? DshUiLimits.softBytes : 8192;
    expect(utf8.encode(source).length, lessThanOrEqualTo(limit), reason: at);
    final keys = (jsonDecode(source) as Map<String, Object?>).keys.toList();
    expect(keys.last, 'children', reason: at);
    expect(keys.indexOf('type'), lessThanOrEqualTo(keys.contains('v') ? 1 : 0), reason: at);
  }
  return count;
}

List<String> _kotlinSection(String name) {
  final source = File(_kotlin).readAsStringSync();
  final start = source.indexOf('private val $name = ');
  final end = source.indexOf('.trimMargin()', start);
  expect(start, greaterThanOrEqualTo(0), reason: name);
  final margin = RegExp(r'^\s*(?:""")?\s*\|(.*?)(?:"""\)?)?$');
  return _trimBlank([
    for (final line in source.substring(start, end).split('\n'))
      if (margin.firstMatch(line) case final m?) m.group(1)!,
  ]);
}

List<String> _trimBlank(List<String> lines) {
  final out = [...lines];
  while (out.isNotEmpty && out.first.trim().isEmpty) {
    out.removeAt(0);
  }
  while (out.isNotEmpty && out.last.trim().isEmpty) {
    out.removeLast();
  }
  return out;
}

void main() {
  group('the pua-visual skill', () {
    test('ships every file in its manifest as a managed skill', () async {
      final manifest = jsonDecode(File('$_skillDir/manifest.json').readAsStringSync()) as Map;
      final files = (manifest['files'] as Map).cast<String, String>();
      final onDisk = {for (final f in Directory(_skillDir).listSync()) f.uri.pathSegments.last}
        ..remove('manifest.json');
      expect(files.keys.toSet(), onDisk);

      final bundle = await loadUiSkillBundle(_readAsset, visualSkillName);
      expect(bundle.name, 'pua-visual');
      final skill = bundle.skillMd;
      expect(skill.split('\n').first, '---', reason: 'DSH ignores a skill whose first line is not ---');
      expect(RegExp(r'^name: pua-visual$', multiLine: true).hasMatch(skill), isTrue);
      expect(RegExp(r'^description: \S', multiLine: true).hasMatch(skill), isTrue);
      expect(RegExp(r'^whenToUse: \S', multiLine: true).hasMatch(skill), isTrue);
      expect(isManagedUiSkill(skill), isTrue);
      for (final link in RegExp(r'\]\((references/[^)]+)\)').allMatches(skill)) {
        expect(bundle.files.keys, contains(link.group(1)), reason: link.group(0));
      }
    });

    test('every chart fragment in the chart reference draws with no issue', () {
      final text = File('$_skillDir/ref-charts.md').readAsStringSync();
      final fragments = RegExp(
        r'^```json\r?\n(\{"type":"chart"[\s\S]*?)\r?\n```\s*$',
        multiLine: true,
      ).allMatches(text).map((m) => m.group(1)!).toList();
      expect(fragments.length, greaterThanOrEqualTo(5));
      for (final (i, fragment) in fragments.indexed) {
        final parsed = parseDshUi('{"type":"stack","children":[$fragment]}');
        expect(parsed, isA<DshUiParsed>(), reason: 'fragment $i: $parsed');
        final view = (parsed as DshUiParsed).view;
        expect(view.issues, isEmpty, reason: 'fragment $i: ${view.issues}');
        expect(view.nodes.whereType<DshUiPlaceholder>(), isEmpty, reason: 'fragment $i');
      }
    });

    test('every card in it parses with no issue', () {
      var total = 0;
      for (final file in Directory(_skillDir).listSync().whereType<File>()) {
        if (!file.path.endsWith('.md')) continue;
        total += _expectCleanCards(file.readAsStringSync(), file.uri.pathSegments.last);
      }
      final examples = _card.allMatches(File('$_skillDir/ref-examples.md').readAsStringSync()).length;
      expect(examples, inInclusiveRange(6, 10));
      expect(total, greaterThanOrEqualTo(examples));
    });
  });

  group('the always-on section', () {
    test('introduces the Android visual response format', () {
      final kotlin = _kotlinSection('DSH_UI_SECTION');
      expect(kotlin.first, '## 可视化回复（dsh-ui）');
    });

    test('stays short, sends the model to the skill and its example parses', () {
      for (final (name, lines) in [
        ('DSH_UI_SECTION', _kotlinSection('DSH_UI_SECTION')),
        ('DSH_UI_SECTION_EN', _kotlinSection('DSH_UI_SECTION_EN')),
      ]) {
        final text = lines.join('\n');
        expect(text, contains('`pua-visual`'), reason: name);
        expect(_expectCleanCards(text, name), 1, reason: name);
        expect(text.length, lessThan(name.endsWith('EN') ? 3200 : 1600), reason: '$name: ${text.length}');
      }
    });
  });
}
