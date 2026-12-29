import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../runtime/runtime_bridge.dart';
import '../state/hosts_state.dart';
import 'ui_config_state.dart';

const uiSkillName = 'pua-ui';
const uiSkillAssetDir = 'assets/skills/pua-ui/';

const pluginSkillName = 'pua-plugin';

const guideSkillName = 'pua-guide';

const supportSkillName = 'pua-support';

const petThemeSkillName = 'pet-theme';

const visualSkillName = 'pua-visual';

const uiSkillManagedMarker = '# pua:managed';

final _safePath = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$');

class UiSkillBundle {
  UiSkillBundle(Map<String, String> files, {this.name = uiSkillName})
    : files = Map.unmodifiable({
        for (final MapEntry(:key, :value) in files.entries)
          if (_safePath.hasMatch(key)) key: value,
      });

  final Map<String, String> files;

  final String name;

  String get skillMd => files['SKILL.md'] ?? '';

  List<MapEntry<String, String>> get writeOrder => [
    ...files.entries.where((e) => e.key != 'SKILL.md'),
    ...files.entries.where((e) => e.key == 'SKILL.md'),
  ];
}

typedef UiAssetReader = Future<String> Function(String key);

Future<UiSkillBundle> loadUiSkillBundle([UiAssetReader? read, String name = uiSkillName, String? os]) async {
  final reader = read ?? (String key) => rootBundle.loadString(key, cache: false);
  final assetDir = 'assets/skills/$name/';
  final manifest = jsonDecode(await reader('${assetDir}manifest.json'));
  final files = (manifest as Map)['files'] as Map;
  final assets = {for (final MapEntry(key: asset, value: target) in files.entries) '$target': '$asset'};
  final loaded = await Future.wait([
    for (final MapEntry(key: target, value: asset) in assets.entries)
      reader('$assetDir$asset').then((text) => MapEntry(target, text)),
  ]);
  return UiSkillBundle(Map.fromEntries(loaded), name: name);
}

bool isManagedUiSkill(String skillMd) {
  final match = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---').firstMatch(skillMd);
  if (match == null) return false;
  return match.group(1)!.split('\n').any((line) => line.trimLeft().startsWith(uiSkillManagedMarker));
}

enum UiSkillInstallResult { installed, updated, unchanged, userOwned, noHome }

Future<UiSkillInstallResult> installUiSkill(Directory rootfs, UiSkillBundle bundle) async {
  final home = Directory('${rootfs.path}/root/.dsh');
  if (!home.existsSync()) return UiSkillInstallResult.noHome;
  final dir = Directory('${home.path}/skills/${bundle.name}');
  final skillFile = File('${dir.path}/SKILL.md');
  final existed = skillFile.existsSync();
  if (existed) {
    String current;
    try {
      current = skillFile.readAsStringSync();
    } catch (_) {
      return UiSkillInstallResult.userOwned;
    }
    if (!isManagedUiSkill(current)) return UiSkillInstallResult.userOwned;
  }
  var changed = false;
  for (final MapEntry(key: path, value: text) in bundle.writeOrder) {
    final file = File('${dir.path}/$path');
    try {
      if (file.existsSync() && file.readAsStringSync() == text) continue;
    } catch (_) {}
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.pua-tmp');
    tmp.writeAsStringSync(text, flush: true);
    tmp.renameSync(file.path);
    changed = true;
  }
  if (!existed) return UiSkillInstallResult.installed;
  return changed ? UiSkillInstallResult.updated : UiSkillInstallResult.unchanged;
}

typedef UiSkillBundleLoader = Future<UiSkillBundle> Function();

final uiSkillBundleLoaderProvider = Provider<UiSkillBundleLoader>((ref) => loadUiSkillBundle);

Future<UiSkillInstallResult?> installLocalUiSkill({
  required RuntimeStatus status,
  required RuntimeBridge bridge,
  required UiRootfsResolver resolve,
  required UiSkillBundle bundle,
}) async {
  if (!status.isRunning || status.token!.isEmpty) return null;
  final root = await resolve();
  if (root == null) return UiSkillInstallResult.noHome;
  final response = await bridge.installManagedSkill(
    requestId: 'ui-${DateTime.now().microsecondsSinceEpoch}',
    expectedRoot: root.path,
    expectedToken: status.token!,
    expectedGeneration: status.managedSkillGeneration,
    name: bundle.name,
    files: bundle.files,
  );
  if (!response.current) return null;
  return UiSkillInstallResult.values.where((value) => value.name == response.result).firstOrNull;
}

abstract interface class UiSkillRemoteInstaller {
  Future<bool> install(BuildContext context, HostRef host, UiSkillBundle bundle);
}

final uiSkillRemoteInstallerProvider = Provider<UiSkillRemoteInstaller?>((ref) => null);

String uiSkillShellScript(UiSkillBundle bundle) {
  final out = StringBuffer()
    ..writeln('set -e')
    ..writeln('d="\${DSH_HOME:-\$HOME/.dsh}/skills/${bundle.name}"')
    ..writeln(
      'if [ -f "\$d/SKILL.md" ] && ! grep -q \'^ *$uiSkillManagedMarker\' "\$d/SKILL.md"; then '
      "echo 'DSHAPP skill=user-owned'; exit 0; fi",
    );
  final dirs = {
    for (final path in bundle.files.keys)
      if (path.contains('/')) path.substring(0, path.lastIndexOf('/')),
  };
  out.writeln('mkdir -p "\$d"${dirs.map((d) => ' "\$d/$d"').join()}');
  var n = 0;
  for (final MapEntry(key: path, value: text) in bundle.writeOrder) {
    var tag = 'DSHGO_EOF_$n';
    while (text.split('\n').contains(tag)) {
      tag = '${tag}_';
    }
    n++;
    final body = text.endsWith('\n') ? text : '$text\n';
    out
      ..writeln("cat > \"\$d/$path.pua-tmp\" <<'$tag'")
      ..write(body)
      ..writeln(tag)
      ..writeln('mv "\$d/$path.pua-tmp" "\$d/$path"');
  }
  out.writeln("echo 'DSHAPP skill=installed'");
  return out.toString();
}

String uiSkillInstallPrompt(UiSkillBundle bundle) {
  final out = StringBuffer()
    ..writeln(appL10n.shellSkillInstallPrompt(uiSkillName))
    ..writeln()
    ..writeln(appL10n.shellSkillInstallDirectory(uiSkillName))
    ..writeln(appL10n.shellSkillInstallFiles)
    ..writeln(
      appL10n.shellSkillInstallCheck('`node "\${DSH_HOME:-\$HOME/.dsh}/skills/$uiSkillName/scripts/check.mjs"`'),
    )
    ..writeln(appL10n.shellSkillInstallConfirm);
  for (final path in const ['SKILL.md', 'schema.json', 'scripts/check.mjs']) {
    final text = bundle.files[path];
    if (text == null) continue;
    final lang = switch (path.split('.').last) {
      'md' => 'markdown',
      'json' => 'json',
      _ => 'js',
    };
    out
      ..writeln()
      ..writeln(appL10n.shellSkillInstallFile(path))
      ..writeln()
      ..writeln('````$lang')
      ..write(text.endsWith('\n') ? text : '$text\n')
      ..writeln('````');
  }
  return out.toString();
}
