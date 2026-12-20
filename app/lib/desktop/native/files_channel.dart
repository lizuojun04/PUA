// `dsh/files` on the desktop: what the engine made, opened or saved. The phone's guest file system,
// and its output scan have no desktop version. PDF pages use Poppler on Linux.

import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';

import '../channels.dart';
import 'pdf.dart';

/// What the shell would run rather than show. Opening these would let a file an agent wrote
/// start itself, so they are shown in their folder instead.
const _runnable = {
  '.exe',
  '.com',
  '.bat',
  '.cmd',
  '.scr',
  '.msi',
  '.lnk',
  '.ps1',
  '.vbs',
  '.vbe',
  '.js',
  '.jse',
  '.wsf',
  '.hta',
  '.cpl',
  '.reg',
  '.jar',
  '.url',
};

String _extension(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 || path.lastIndexOf(RegExp(r'[\\/]')) > dot ? '' : path.substring(dot).toLowerCase();
}

Future<String> linuxOpenTarget(File file) async {
  final path = await file.resolveSymbolicLinks();
  final stat = await FileStat.stat(path);
  if (stat.type == FileSystemEntityType.directory) return path;
  final extension = _extension(path);
  if (stat.type != FileSystemEntityType.file ||
      stat.mode & 0x49 != 0 ||
      _runnable.contains(extension) ||
      const {'.desktop', '.sh', '.appimage', '.run'}.contains(extension)) {
    return File(path).parent.path;
  }
  return path;
}

Future<Object?> handleFilesChannel(String method, Object? arguments) async {
  final args = arguments is Map ? arguments : const {};
  switch (method) {
    case 'pdfInfo' || 'pdfPage' || 'pdfClose' when Platform.isLinux:
      return desktopPdf(method, args);
    case 'open':
      final path = args['path'] as String;
      if (Platform.isLinux) {
        try {
          final target = await linuxOpenTarget(File(path));
          final result = await Process.run('xdg-open', [target]);
          if (result.exitCode != 0) throw PlatformException(code: 'open_failed', message: result.stderr as String);
        } on IOException catch (error) {
          throw PlatformException(code: 'open_failed', message: error.toString());
        }
      } else if (_runnable.contains(_extension(path))) {
        await Process.run('explorer.exe', ['/select,$path']);
      } else {
        // explorer answers 1 even when it worked; the file's own program opens it.
        await Process.run('explorer.exe', [path]);
      }
      return null;
    case 'saveToDownloads':
      final downloads = await getDownloadsDirectory();
      if (downloads == null) throw PlatformException(code: 'downloads_unavailable');
      final folder = Directory('${downloads.path}${Platform.pathSeparator}${Platform.isLinux ? 'PUA' : 'DSH-Go'}');
      await folder.create(recursive: true);
      final name = (args['name'] as String).split(RegExp(r'[\\/]')).last;
      return saveDownload(File(args['path'] as String), folder, name);
    case 'resolveGuest':
      return null;
    case 'listOutputs':
      return const <Object?>[];
  }
  return DesktopChannels.notAvailable;
}

Future<String> saveDownload(File source, Directory folder, String name) async {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = name.substring(stem.length);
  for (var i = 0; ; i++) {
    final candidate = i == 0 ? name : '$stem ($i)$extension';
    final target = File('${folder.path}${Platform.pathSeparator}$candidate');
    try {
      await target.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    try {
      return (await source.copy(target.path)).path;
    } on FileSystemException {
      await target.delete();
      rethrow;
    }
  }
}
