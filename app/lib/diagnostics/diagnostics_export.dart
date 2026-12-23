import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../state/artifacts.dart' show FilesChannel, filesChannelProvider, savedInChosenPlace;
import '../l10n/l10n.dart';
import 'diagnostics_bundle.dart';

enum DiagnosticsStep { collecting, packing, sharing, saving }

class DiagnosticsExporter {
  DiagnosticsExporter({
    required this.collect,
    required this.files,
    Future<ShareResultStatus> Function(ShareParams params)? share,
    Future<Directory> Function()? cacheRoot,
    DateTime Function()? clock,
  }) : _share = share ?? _systemShare,
       _cacheRoot = cacheRoot ?? getTemporaryDirectory,
       _clock = clock ?? DateTime.now;

  final Future<DiagnosticsSnapshot> Function(DateTime at) collect;
  final FilesChannel files;
  final Future<ShareResultStatus> Function(ShareParams params) _share;
  final Future<Directory> Function() _cacheRoot;
  final DateTime Function() _clock;

  static Future<ShareResultStatus> _systemShare(ShareParams params) async =>
      (await SharePlus.instance.share(params)).status;

  Future<File> build({void Function(DiagnosticsStep step)? onStep}) => _build(onStep: onStep);

  Future<File> _build({Directory? target, void Function(DiagnosticsStep step)? onStep}) async {
    final at = _clock();
    onStep?.call(DiagnosticsStep.collecting);
    final snapshot = await collect(at);
    onStep?.call(DiagnosticsStep.packing);
    final bytes = DiagnosticsBundle.build(snapshot);
    final dir = target ?? Directory('${(await _cacheRoot()).path}/diagnostics');
    await dir.create(recursive: true);
    if (target == null) {
      for (final old in dir.listSync().whereType<File>()) {
        if (old.path.endsWith('.zip')) old.deleteSync();
      }
    }
    final file = File('${dir.path}/${DiagnosticsBundle.fileName(at)}');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<bool> share({void Function(DiagnosticsStep step)? onStep}) async {
    final file = await build(onStep: onStep);
    onStep?.call(DiagnosticsStep.sharing);
    final name = file.uri.pathSegments.last;
    final status = await _share(
      ShareParams(
        files: [XFile(file.path, mimeType: DiagnosticsBundle.mime, name: name)],
        fileNameOverrides: [name],
        subject: appL10n.stateDiagnosticsSubject,
      ),
    );
    return status == ShareResultStatus.success;
  }

  Future<String> saveToDownloads({void Function(DiagnosticsStep step)? onStep}) async {
    final dir = await Directory('${(await _cacheRoot()).path}/diagnostics').create(recursive: true);
    final operation = await dir.createTemp('save-');
    try {
      final file = await _build(target: operation, onStep: onStep);
      onStep?.call(DiagnosticsStep.saving);
      return await files.saveToDownloads(file.path, name: file.uri.pathSegments.last, mime: DiagnosticsBundle.mime);
    } finally {
      try {
        await operation.delete(recursive: true);
      } catch (_) {
      }
    }
  }
}

String diagnosticsErrorText(Object error) => switch (error) {
  PlatformException(code: 'permission') => appL10n.stateStoragePermission,
  FileSystemException() => appL10n.stateDiagnosticsStorageFull,
  _ => appL10n.stateDiagnosticsExportFailed,
};

String diagnosticsSavedText(String where) => savedInChosenPlace(where)
    ? appL10n.harmonySaved
    : appL10n.stateDiagnosticsSaved(where.replaceFirst(RegExp(r'^Download/'), appL10n.stateDownloadsPrefix));

final diagnosticsExporterProvider = Provider<DiagnosticsExporter>(
  (ref) => DiagnosticsExporter(
    collect: (at) => collectDiagnostics(ref, at, includeSystemIme: true),
    files: ref.watch(filesChannelProvider),
  ),
);
