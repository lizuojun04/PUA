import 'dart:io';

import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late UiSkillBundle bundle;
  late Directory root;

  setUpAll(() async => bundle = await loadUiSkillBundle(readAssetFromDisk));

  setUp(() => root = tempRootfs());
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Directory skillDir(Directory rootfs) => Directory('${rootfs.path}/root/.dsh/skills/pua-ui');

  void expectInstalled(Directory dir) {
    for (final MapEntry(key: path, value: text) in bundle.files.entries) {
      expect(File('${dir.path}/$path').readAsStringSync(), text, reason: path);
    }
    expect(dir.listSync(recursive: true).where((e) => e.path.endsWith('.pua-tmp')), isEmpty);
  }

  test('the bundle has the skill, the schema, the checker and examples in place', () {
    expect(bundle.files.keys, containsAll(['SKILL.md', 'schema.json', 'scripts/check.mjs', 'examples/full.json']));
    expect(bundle.writeOrder.last.key, 'SKILL.md');
  });

  test('installs, then leaves current files alone, then repairs a changed one', () async {
    expect(await installUiSkill(root, bundle), UiSkillInstallResult.installed);
    expectInstalled(skillDir(root));

    final check = File('${skillDir(root).path}/scripts/check.mjs');
    final before = check.statSync().modified;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await installUiSkill(root, bundle), UiSkillInstallResult.unchanged);
    expect(check.statSync().modified, before);

    check.writeAsStringSync('// broken');
    File('${skillDir(root).path}/examples/full.json').deleteSync();
    expect(await installUiSkill(root, bundle), UiSkillInstallResult.updated);
    expectInstalled(skillDir(root));
  });

  test('a SKILL.md without the managed line is the person\'s: not touched', () async {
    await installUiSkill(root, bundle);
    final skill = File('${skillDir(root).path}/SKILL.md');
    final mine = skill.readAsStringSync().replaceFirst(RegExp(r'^# pua:managed.*\n', multiLine: true), '');
    skill.writeAsStringSync('$mine\n我的补充\n');
    File('${skillDir(root).path}/schema.json').writeAsStringSync('{}');
    expect(await installUiSkill(root, bundle), UiSkillInstallResult.userOwned);
    expect(skill.readAsStringSync(), endsWith('我的补充\n'));
    expect(File('${skillDir(root).path}/schema.json').readAsStringSync(), '{}');
  });

  test('no DSH home yet: nothing is written', () async {
    root.deleteSync(recursive: true);
    root = tempRootfs(withHome: false);
    expect(await installUiSkill(root, bundle), UiSkillInstallResult.noHome);
    expect(Directory('${root.path}/root').existsSync(), isFalse);
  });
}
