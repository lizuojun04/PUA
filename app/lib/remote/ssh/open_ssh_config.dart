import 'dart:convert';
import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';

final sshAliasPattern = RegExp(r'^[a-zA-Z0-9_][\w.-]*$');

/// Discover literal names only. OpenSSH evaluates Match, ProxyJump, credentials
/// and the effective hostname when the user actually connects.
Future<List<String>> openSshAliases(String home) async {
  final names = <String>{};
  try {
    await for (final entry in Directory('$home/.pua/hosts').list()) {
      final name = entry.uri.pathSegments.last;
      if (sshAliasPattern.hasMatch(name)) names.add(name);
    }
  } on FileSystemException {
    // The CLI registry is optional.
  }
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
          // Relative Includes are rooted in ~/.ssh even in a nested file.
          final path = value.startsWith('~/') ? '$home/${value.substring(2)}' : value;
          try {
            await for (final entry in Glob(path).list(root: '$home/.ssh')) {
              if (await FileSystemEntity.isFile(entry.path)) await read(File(entry.path));
            }
          } on FormatException {
            // A malformed glob must not hide later Host entries.
          } on FileSystemException {
            // Missing or unreadable include.
          }
        }
      }
    } on FileSystemException {
      // Manual entry is also valid without a user config.
    }
  }

  await read(File('$home/.ssh/config'));
  return names.toList();
}
