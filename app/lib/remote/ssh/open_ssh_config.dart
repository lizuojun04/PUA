import 'dart:convert';
import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';

final sshAliasPattern = RegExp(r'^[a-zA-Z0-9_][\w.-]*$');

Future<List<String>> openSshAliases(String home) async {
  final names = <String>{};
  try {
    await for (final entry in Directory('$home/.pua/hosts').list()) {
      final name = entry.uri.pathSegments.last;
      if (sshAliasPattern.hasMatch(name)) names.add(name);
    }
  } on FileSystemException catch (_) {}
  final visited = <String>{};
  final directive = RegExp(r'^\s*(host|include)(?:\s*=\s*|\s+)(.+)$', caseSensitive: false);
  final word = RegExp(r'''"([^"]*)"|'([^']*)'|([^\s#]+)|#.*''');

  Future<void> read(File file) async {
    try {
      if (!visited.add(await file.resolveSymbolicLinks())) return;
      final lines = file.openRead().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter());
      await for (final line in lines) {
        final match = directive.firstMatch(line);
        if (match == null) continue;
        for (final token in word.allMatches(match[2]!)) {
          if (token[0]!.startsWith('#')) break;
          final value = token[1] ?? token[2] ?? token[3]!;
          if (match[1]!.toLowerCase() == 'host') {
            if (sshAliasPattern.hasMatch(value)) names.add(value);
            continue;
          }
          final path = value.startsWith('~/') ? '$home/${value.substring(2)}' : value;
          try {
            await for (final entry in Glob(path).list(root: '$home/.ssh')) {
              if (await FileSystemEntity.isFile(entry.path)) await read(File(entry.path));
            }
          } on FormatException catch (_) {} on FileSystemException catch (_) {}
        }
      }
    } on FileSystemException catch (_) {}
  }

  await read(File('$home/.ssh/config'));
  return names.toList();
}
