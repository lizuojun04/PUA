import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../runtime/local_paths.dart';
import 'share_models.dart';

const managedAgentsMarker = '<!-- dsh-app:managed';

class LocalSkill {
  const LocalSkill({required this.skill, this.description});

  final SharedSkill skill;

  final String? description;

  String get name => skill.name;
}

class GuestFs {
  GuestFs(this.root);

  final Directory root;

  static const dshHome = '/root/.dsh';

  static const agentsHome = '/root/.agents';

  static const skillsRoot = '$dshHome/skills';

  static const importedAgentsMd = '$agentsHome/AGENTS.md';

  static Future<GuestFs?> local() async {
    try {
      final dir = Directory(LocalPaths.root ?? '${(await getApplicationSupportDirectory()).path}/runtime/rootfs');
      return dir.existsSync() ? GuestFs(dir) : null;
    } catch (_) {
      return null;
    }
  }

  File file(String guestPath) => File('${root.path}/${guestPath.replaceFirst(RegExp(r'^/+'), '')}');

  Directory dir(String guestPath) => Directory('${root.path}/${guestPath.replaceFirst(RegExp(r'^/+'), '')}');

  Future<String?> readUserAgentsMd() async {
    for (final path in ['$dshHome/AGENTS.md', importedAgentsMd]) {
      final f = file(path);
      try {
        if (!f.existsSync() || f.lengthSync() > ProfileShare.maxAgentsMdChars * 4) continue;
        final text = f.readAsStringSync();
        if (text.trimLeft().startsWith(managedAgentsMarker) || text.trim().isEmpty) continue;
        return text.length <= ProfileShare.maxAgentsMdChars ? text : null;
      } catch (_) {}
    }
    return null;
  }

  Future<String?> readImportedAgentsMd() async {
    final f = file(importedAgentsMd);
    try {
      return f.existsSync() ? f.readAsStringSync() : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<LocalSkill>> readUserSkills() async {
    final out = <String, LocalSkill>{};
    for (final rootPath in [skillsRoot, '$agentsHome/skills']) {
      final d = dir(rootPath);
      if (!d.existsSync()) continue;
      final entries = d.listSync(followLinks: false)..sort((a, b) => a.path.compareTo(b.path));
      for (final entry in entries) {
        final base = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (base.startsWith('.')) continue;
        try {
          if (entry is Directory) {
            final skillMd = File('${entry.path}/SKILL.md');
            if (!skillMd.existsSync()) continue;
            final files = _readFolder(entry);
            if (files == null || !files.containsKey('SKILL.md')) continue;
            final name = _frontMatter(files['SKILL.md']!)['name'] ?? base;
            if (!_validName(base) || out.containsKey(base)) continue;
            out[base] = LocalSkill(
              skill: SharedSkill(name: base, files: files),
              description: _frontMatter(files['SKILL.md']!)['description'] ?? (name == base ? null : name),
            );
          } else if (entry is File && base.endsWith('.md')) {
            final name = base.substring(0, base.length - 3);
            if (!_validName(name) || out.containsKey(name) || entry.lengthSync() > SharedSkill.maxFileChars) continue;
            final text = entry.readAsStringSync();
            out[name] = LocalSkill(
              skill: SharedSkill(name: name, files: {'SKILL.md': text}),
              description: _frontMatter(text)['description'],
            );
          }
        } catch (_) {
        }
      }
    }
    return out.values.toList();
  }

  static bool _validName(String name) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(name);

  static Map<String, String>? _readFolder(Directory folder) {
    final files = <String, String>{};
    final prefix = folder.path.endsWith('/') ? folder.path : '${folder.path}/';
    for (final entity in folder.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = entity.path.substring(prefix.length);
      if (!SharedSkill.isSafePath(rel)) {
        if (rel.split('/').any((s) => s.startsWith('.'))) continue;
        return null;
      }
      if (files.length >= SharedSkill.maxFiles || entity.lengthSync() > SharedSkill.maxFileChars) return null;
      try {
        files[rel] = utf8.decode(entity.readAsBytesSync());
      } on FormatException {
        return null;
      }
    }
    return files;
  }

  static Map<String, String> _frontMatter(String text) {
    final match = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---').firstMatch(text);
    if (match == null) return const {};
    final out = <String, String>{};
    for (final line in match.group(1)!.split('\n')) {
      final m = RegExp(r'^(name|description):\s*(.+?)\s*$').firstMatch(line);
      if (m == null) continue;
      var value = m.group(2)!;
      if (value.length >= 2 && (value.startsWith('"') || value.startsWith("'")) && value.endsWith(value[0])) {
        value = value.substring(1, value.length - 1);
      }
      out[m.group(1)!] = value;
    }
    return out;
  }

  Map<String, String>? readSkill(String name) {
    final folder = dir('$skillsRoot/$name');
    if (folder.existsSync()) return _readFolder(folder);
    final flat = file('$skillsRoot/$name.md');
    if (flat.existsSync()) {
      try {
        return {'SKILL.md': flat.readAsStringSync()};
      } catch (_) {}
    }
    return null;
  }

  Map<String, List<int>>? readSkillForImport(String name) {
    if (!_validName(name)) throw const FormatException('invalid skill name');
    final root = dir(skillsRoot);
    final List<FileSystemEntity> entries;
    try {
      entries = root.listSync(followLinks: false);
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode == 2) return null;
      rethrow;
    }
    final folderPath = '${root.path}/$name';
    final flatPath = '${root.path}/$name.md';
    final matches = entries.where((entry) => entry.path == folderPath || entry.path == flatPath).toList();
    if (matches.isEmpty) return null;
    if (matches.length != 1) throw const FormatException('ambiguous skill files');
    final files = <String, List<int>>{};
    var entriesRead = 0;
    void read(File source, String relative) {
      if (FileSystemEntity.typeSync(source.path, followLinks: false) != FileSystemEntityType.file) {
        throw const FormatException('unsupported skill entry');
      }
      if (!SharedSkill.isSafePath(relative) || files.length >= SharedSkill.maxFiles) {
        throw const FormatException('skill cannot be backed up completely');
      }
      final input = source.openSync();
      try {
        final bytes = input.readSync(SharedSkill.maxFileChars + 1);
        if (bytes.length > SharedSkill.maxFileChars) throw const FormatException('skill file too large');
        utf8.decode(bytes);
        files[relative] = bytes;
      } finally {
        input.closeSync();
      }
    }

    void walk(Directory directory, String prefix) {
      for (final entry in directory.listSync(followLinks: false)) {
        if (++entriesRead > SharedSkill.maxFiles * 4) throw const FormatException('too many skill entries');
        final relative = '$prefix${entry.path.substring(directory.path.length + 1)}';
        if (!SharedSkill.isSafePath(relative)) throw const FormatException('unsupported skill entry');
        if (entry is File) {
          read(entry, relative);
        } else if (entry is Directory &&
            FileSystemEntity.typeSync(entry.path, followLinks: false) == FileSystemEntityType.directory &&
            relative.split('/').length < 4) {
          walk(entry, '$relative/');
        } else {
          throw const FormatException('unsupported skill entry');
        }
      }
    }

    final entry = matches.single;
    if (entry is Directory &&
        entry.path == folderPath &&
        FileSystemEntity.typeSync(entry.path, followLinks: false) == FileSystemEntityType.directory) {
      walk(entry, '');
    } else if (entry is File && entry.path == flatPath) {
      read(entry, 'SKILL.md');
    } else {
      throw const FormatException('unsupported skill entry');
    }
    return files;
  }

  void writeSkill(SharedSkill skill) {
    final folder = dir('$skillsRoot/${skill.name}');
    final flat = file('$skillsRoot/${skill.name}.md');
    final staging = dir('$skillsRoot.dsh-app-tmp/${skill.name}');
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    staging.createSync(recursive: true);
    for (final MapEntry(key: rel, value: text) in skill.files.entries) {
      if (!SharedSkill.isSafePath(rel)) continue;
      final target = File('${staging.path}/$rel');
      target.parent.createSync(recursive: true);
      target.writeAsStringSync(text, flush: true);
    }
    if (flat.existsSync()) flat.deleteSync();
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    folder.parent.createSync(recursive: true);
    staging.renameSync(folder.path);
  }

  Future<void> deleteImportedAgentsMd() async {
    final f = file(importedAgentsMd);
    if (f.existsSync()) f.deleteSync();
  }

  Future<void> writeImportedAgentsMd(String text) async {
    final f = file(importedAgentsMd);
    f.parent.createSync(recursive: true);
    final tmp = File('${f.path}.dsh-app-tmp');
    tmp.writeAsStringSync(text, flush: true);
    tmp.renameSync(f.path);
  }
}

final guestFsProvider = FutureProvider<GuestFs?>((ref) => GuestFs.local());
