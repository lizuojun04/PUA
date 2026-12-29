import 'dart:io';

import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late UiSkillBundle ui;
  late UiSkillBundle plugin;
  late Directory root;

  setUpAll(() async {
    ui = await loadUiSkillBundle(readAssetFromDisk);
    plugin = await loadUiSkillBundle(readAssetFromDisk, pluginSkillName);
  });

  setUp(() => root = tempRootfs());
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Directory dirOf(String name) => Directory('${root.path}/root/.dsh/skills/$name');

  test('the plugin skill bundle: checker, schemas, template; SKILL.md last and managed', () {
    expect(plugin.name, pluginSkillName);
    expect(ui.name, uiSkillName);
    expect(
      plugin.files.keys,
      containsAll([
        'SKILL.md',
        'kit/bin/check.mjs',
        'kit/lib/check.js',
        'kit/lib/bridge/manifest.js',
        'kit/schema/view.schema.json',
        'template/package.json',
        'template/cordis.patch.yml',
        'template/lib/index.js',
      ]),
    );
    expect(plugin.writeOrder.last.key, 'SKILL.md');
    expect(isManagedUiSkill(plugin.skillMd), isTrue);
  });

  test('installs into skills/pua-plugin, next to pua-ui, with the same rules', () async {
    expect(await installUiSkill(root, plugin), UiSkillInstallResult.installed);
    for (final MapEntry(key: path, value: text) in plugin.files.entries) {
      expect(File('${dirOf(pluginSkillName).path}/$path').readAsStringSync(), text, reason: path);
    }
    expect(dirOf(uiSkillName).existsSync(), isFalse);
    expect(await installUiSkill(root, plugin), UiSkillInstallResult.unchanged);

    final skill = File('${dirOf(pluginSkillName).path}/SKILL.md');
    skill.writeAsStringSync(skill.readAsStringSync().replaceFirst(RegExp(r'^# pua:managed.*\n', multiLine: true), ''));
    expect(await installUiSkill(root, plugin), UiSkillInstallResult.userOwned);
  });

  test('the SSH script writes the plugin skill into its own folder', () {
    final script = uiSkillShellScript(plugin);
    expect(script, contains('/skills/pua-plugin"'));
    expect(script, contains('"\$d/kit/lib/bridge"'));
  });
}
