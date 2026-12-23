import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/l10n.dart';
import 'artifacts.dart';
import 'connection_state.dart';

class SessionLogExporter {
  SessionLogExporter({
    required this.connection,
    required this.channel,
    Future<void> Function(ShareParams params)? share,
    Future<Directory> Function()? cacheRoot,
  }) : _share = share ?? _systemShare,
       _cacheRoot = cacheRoot ?? getTemporaryDirectory;

  final HostConnection? connection;
  final FilesChannel channel;
  final Future<void> Function(ShareParams params) _share;
  final Future<Directory> Function() _cacheRoot;

  static const mime = 'application/zip';

  static Future<void> _systemShare(ShareParams params) async {
    await SharePlus.instance.share(params);
  }

  bool get supported => connection?.client.canExportSessionLog ?? false;

  Future<void> share(String sessionId) async {
    final conn = connection;
    if (conn == null) throw const DshTransportException('offline');
    final bytes = await conn.client.exportSessionLog(sessionId);
    final name = sessionLogZipName(sessionId);
    await _share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: mime, name: name)],
        fileNameOverrides: [name],
      ),
    );
  }

  Future<String> saveToDownloads(String sessionId) async {
    final conn = connection;
    if (conn == null) throw const DshTransportException('offline');
    final bytes = await conn.client.exportSessionLog(sessionId);
    final root = await _cacheRoot();
    final exports = await Directory('${root.path}/exports').create(recursive: true);
    final operation = await exports.createTemp('save-');
    try {
      final name = sessionLogZipName(sessionId);
      final file = File('${operation.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      return await channel.saveToDownloads(file.path, name: name, mime: mime);
    } finally {
      try {
        await operation.delete(recursive: true);
      } catch (_) {
      }
    }
  }
}

String sessionExportErrorText(Object error) {
  final code = switch (error) {
    DshRemoteException(:final code) => code,
    PlatformException(:final code) => code,
    DshTransportException() || DshCarrierLostException() || DshClosedException() => 'offline',
    _ => '',
  };
  return switch (code) {
    'session-export/unsupported' => appL10n.stateExportRelayUnsupported,
    'session-export/http-404' => appL10n.stateExportChatMissing,
    'permission' => appL10n.stateStoragePermission,
    'offline' => appL10n.commonEngineUnreachable,
    _ when code.startsWith('session-export/http-') => appL10n.stateExportFailed,
    _ => appL10n.stateExportFailed,
  };
}

final sessionLogExporterProvider = Provider<SessionLogExporter>(
  (ref) => SessionLogExporter(
    connection: ref.watch(activeConnectionProvider).value,
    channel: ref.watch(filesChannelProvider),
  ),
);
