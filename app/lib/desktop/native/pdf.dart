import 'dart:io';

import 'package:flutter/services.dart';

/// One process per visible page. No document-wide handle is shared between tabs.
Future<Object?> desktopPdf(String method, Map args) async {
  if (method == 'pdfClose') return null;
  final path = args['path'] as String;
  try {
    if (method == 'pdfInfo') {
      final result = await Process.run('pdfinfo', ['-f', '1', '-l', '2147483647', path], environment: {'LC_ALL': 'C'});
      if (result.exitCode != 0) throw PlatformException(code: 'pdf-invalid');
      final sizes = RegExp(r'^Page\s+\d+ size:\s+([\d.]+) x ([\d.]+) pts.*\nPage\s+\d+ rot:\s+(\d+)', multiLine: true);
      final pages = <Map<String, int>>[];
      for (final match in sizes.allMatches(result.stdout as String)) {
        final rotated = int.parse(match[3]!) % 180 != 0;
        pages.add({
          'width': double.parse(match[rotated ? 2 : 1]!).ceil(),
          'height': double.parse(match[rotated ? 1 : 2]!).ceil(),
        });
      }
      if (pages.isEmpty) throw PlatformException(code: 'pdf-invalid');
      return pages;
    }
    final page = (args['page'] as int) + 1;
    final result = await Process.run('pdftocairo', [
      '-f',
      '$page',
      '-singlefile',
      '-scale-to-x',
      '${args['width']}',
      '-scale-to-y',
      '-1',
      '-png',
      path,
      '-',
    ], stdoutEncoding: null);
    if (result.exitCode != 0) throw PlatformException(code: 'pdf-invalid');
    return result.stdout as Uint8List;
  } on ProcessException {
    throw PlatformException(code: 'pdf-tools');
  }
}
