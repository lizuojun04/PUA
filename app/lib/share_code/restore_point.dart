import 'dart:convert';
import 'dart:io';

import 'guest_fs.dart';
import 'share_models.dart';

class RestorePoint {
  RestorePoint(this.fs);

  final GuestFs fs;

  File get lkgFile => File('${fs.root.parent.path}/lkg/lkg.json');

  Directory get _profile => fs.dir('${GuestFs.dshHome}/profiles/web');

  Future<bool> pinCurrentProfile({DateTime? now}) async {
    try {
      final pkg = File('${_profile.path}/package.json');
      if (!pkg.existsSync()) return false;
      final json = jsonDecode(pkg.readAsStringSync());
      if (json is! Map) return false;
      final dsh = json['dsh'];
      final profile = dsh is Map ? dsh['profile'] : null;
      final bundles = [
        if (profile is Map && profile['bundles'] is List)
          for (final b in profile['bundles'] as List)
            if (b is String) b,
      ];
      final depsJson = json['dependencies'];
      final deps = [
        if (depsJson is Map)
          for (final k in depsJson.keys)
            if (k is String) k,
      ];
      final versions = <String, String>{};
      for (final name in deps) {
        try {
          final manifest = jsonDecode(File('${_profile.path}/node_modules/$name/package.json').readAsStringSync());
          final version = manifest is Map ? manifest['version'] : null;
          if (version is String && version.isNotEmpty) versions[name] = version;
        } catch (_) {}
      }
      final patchFile = File('${_profile.path}/cordis.patch.yml');
      final patch = patchFile.existsSync() ? patchFile.readAsStringSync() : null;
      final record = {
        'at': (now ?? DateTime.now()).millisecondsSinceEpoch,
        'bundles': bundles,
        'deps': deps,
        'versions': versions,
        'patch': patch,
      };
      final target = lkgFile;
      target.parent.createSync(recursive: true);
      final tmp = File('${target.path}.share-tmp');
      tmp.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(record)}\n', flush: true);
      tmp.renameSync(target.path);
      return true;
    } catch (_) {
      return false;
    }
  }

  String backupDir(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return '${GuestFs.dshHome}/backups/share-import-$stamp';
  }

  void replaceSkill(String backup, SharedSkill skill) {
    final files = fs.readSkillForImport(skill.name);
    if (files != null) {
      final parent = fs.dir('$backup/skills');
      parent.createSync(recursive: true);
      final slot = fs.dir('$backup/skills/${skill.name}');
      if (parent.listSync(followLinks: false).any((entry) => entry.path == slot.path)) {
        throw const FileSystemException('skill backup already exists');
      }
      slot.createSync();
      for (final MapEntry(key: rel, value: bytes) in files.entries) {
        final target = File('${slot.path}/$rel');
        target.parent.createSync(recursive: true);
        target.writeAsBytesSync(bytes, flush: true);
      }
    }
    fs.writeSkill(skill);
  }

  Future<void> backupAgentsMd(String backup) async {
    final source = fs.file(GuestFs.importedAgentsMd);
    if (!source.existsSync()) return;
    final parent = fs.dir(backup).parent;
    parent.createSync(recursive: true);
    final prefix = backup.substring(backup.lastIndexOf('/') + 1);
    final saved = parent.createTempSync('$prefix-');
    final target = File('${saved.path}/AGENTS.md');
    source.copySync(target.path);
  }
}
