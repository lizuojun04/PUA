library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'carrier.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

class DshFileStat {
  const DshFileStat({required this.absolutePath, required this.version, this.bytes});

  factory DshFileStat.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DshFileStat(
      absolutePath: asString(map['absolutePath']) ?? '',
      version: asString(map['version']) ?? '',
      bytes: asInt(map['bytes']),
    );
  }

  final String absolutePath;

  final String version;

  final int? bytes;
}

const int fileWindowBytes = 1024 * 1024;

abstract interface class WorkspaceDownloadCarrier implements DshCarrier {
  Future<int?> downloadWorkspaceFile(
    String sessionId,
    String path,
    DshFileStat stat, {
    required FutureOr<void> Function(Uint8List chunk) onChunk,
    void Function(int received, int total)? onProgress,
    int? maxBytes,
  });
}

extension DshFilesApi on DshClient {
  Future<DshFileStat> statFile(String sessionId, String path) async {
    final value = await rpc.call('workspaceFiles/stat', {'workspaceFileScopeId': sessionId, 'path': path});
    return DshFileStat.fromJson(value);
  }

  bool isEngineUrl(String url) {
    final carrier = this.carrier;
    return carrier is DshHttpCarrier && carrier.connection.ownUri(url) != null;
  }

  Future<Uint8List> readEngineUrl(String url, {required int maxBytes}) async {
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) throw ArgumentError.value(url, 'url', 'not this engine');
    final response = await carrier.connection.getBoundedOwn(url, maxBytes: maxBytes, autoUncompress: true);
    if (response.statusCode == 200) return response.body;
    throw DshHttpException(response.statusCode, 'GET ${Uri.parse(url).path}: HTTP ${response.statusCode}');
  }

  bool get canReadFileBytes => carrier is DshHttpCarrier || supportsEndpoint('workspaceFiles/readBytes');

  Future<int> readFile(
    String sessionId,
    String path, {
    required FutureOr<void> Function(Uint8List chunk) onChunk,
    void Function(int received, int? total)? onProgress,
    int? maxBytes,
  }) async {
    final stat = await statFile(sessionId, path);
    final total = stat.bytes;
    if (maxBytes != null && total != null && total > maxBytes) {
      throw DshRemoteException('workspace-file/too-large', '"$path" is $total bytes (limit $maxBytes)', {
        'path': path,
        'limit': maxBytes,
      });
    }
    onProgress?.call(0, total);
    if (!supportsEndpoint('workspaceFiles/readBytes')) {
      throw DshRemoteException('workspace-file/unsupported', 'this connection cannot read file bytes', {'path': path});
    }
    final source = carrier;
    if (source is WorkspaceDownloadCarrier) {
      final count = await source.downloadWorkspaceFile(
        sessionId,
        path,
        stat,
        onChunk: onChunk,
        onProgress: onProgress,
        maxBytes: maxBytes,
      );
      if (count != null) {
        final after = await statFile(sessionId, path);
        if (after.absolutePath != stat.absolutePath ||
            after.version != stat.version ||
            (after.bytes != null && after.bytes != count)) {
          throw DshRemoteException('workspace-file/changed', '"$path" changed while reading', {'path': path});
        }
        return count;
      }
    }
    var delivered = 0;
    Future<void> sink(Uint8List chunk) async {
      delivered += chunk.length;
      await onChunk(chunk);
    }

    try {
      return await _readWindows(
        sessionId,
        path,
        sink,
        onProgress,
        maxBytes,
        total,
        stat.version.isEmpty ? null : stat.version,
      );
    } on DshProtocolException {
      final carrier = this.carrier;
      if (carrier is! DshHttpCarrier || delivered > 0) rethrow;
      final bytes = await _readWhole(carrier, stat.absolutePath.isEmpty ? path : stat.absolutePath, path, maxBytes);
      await onChunk(bytes);
      onProgress?.call(bytes.length, total ?? bytes.length);
      return bytes.length;
    }
  }

  Future<Uint8List> _readWhole(DshHttpCarrier carrier, String absolute, String path, int? maxBytes) async {
    final response = maxBytes == null
        ? await carrier.connection.get('/api/file', query: {'path': absolute}, timeout: const Duration(minutes: 5))
        : await carrier.connection.getBounded(
            '/api/file',
            query: {'path': absolute},
            maxBytes: maxBytes,
            timeout: const Duration(minutes: 5),
          );
    if (response.statusCode == 200) return response.body;
    throw DshRemoteException(
      switch (response.statusCode) {
        404 => 'workspace-file/not-found',
        403 => 'workspace-file/not-allowed',
        413 => 'workspace-file/too-large',
        _ => 'workspace-file/http-${response.statusCode}',
      },
      '/api/file: HTTP ${response.statusCode} ${response.text}'.trim(),
      {'path': path},
    );
  }

  Future<int> _readWindows(
    String sessionId,
    String path,
    FutureOr<void> Function(Uint8List chunk) onChunk,
    void Function(int received, int? total)? onProgress,
    int? maxBytes,
    int? total,
    String? expectedVersion,
  ) async {
    var offset = 0;
    while (true) {
      final value = asMapOrEmpty(
        await rpc.call('workspaceFiles/readBytes', {
          'workspaceFileScopeId': sessionId,
          'path': path,
          'options': {
            'range': {'offset': offset, 'length': fileWindowBytes},
          },
        }),
      );
      final version = asString(value['version']);
      if (version != null && version.isNotEmpty) {
        if (expectedVersion != null && version != expectedVersion) {
          throw DshRemoteException('workspace-file/changed', '"$path" changed while reading', {'path': path});
        }
        expectedVersion ??= version;
      }
      final raw = value['data'];
      final data = raw is String && raw.length > 256 * 1024 ? await _decodeLargeFileWindow(raw) : _bytesOf(raw);
      offset += data.length;
      if (maxBytes != null && offset > maxBytes) {
        throw DshRemoteException('workspace-file/too-large', '"$path" exceeds $maxBytes bytes', {
          'path': path,
          'limit': maxBytes,
        });
      }
      if (data.isNotEmpty) await onChunk(data);
      onProgress?.call(offset, asInt(value['bytes']) ?? total);
      if (value['eof'] == true || data.isEmpty) return offset;
    }
  }

  Future<({Uint8List pdf, List<String> missingFonts})> renderOfficePdf(String sessionId, String path) async {
    const current = 'officeKit/render';
    if (!supportsEndpoint(current)) {
      throw DshRemoteException('workspace-file/unsupported', 'this connection cannot convert Office files', {
        'path': path,
      });
    }
    Future<Object?> render(String endpoint) => rpc.call(endpoint, {
      'workspaceFileScopeId': sessionId,
      'path': path,
      'priority': 'foreground',
    }, const Duration(minutes: 3));

    final result = await render(current);
    final value = asMapOrEmpty(result);
    final raw = value['data'];
    return (
      pdf: raw is String && raw.length > 256 * 1024 ? await _decodeLargeFileWindow(raw) : _bytesOf(raw),
      missingFonts: [for (final font in asListOrEmpty(value['missingFonts'])) ?asString(font)],
    );
  }

  Future<Uint8List> readFileBytes(String sessionId, String path, {int? maxBytes}) async {
    final builder = BytesBuilder(copy: false);
    await readFile(sessionId, path, onChunk: builder.add, maxBytes: maxBytes);
    return builder.takeBytes();
  }
}

Uint8List _bytesOf(Object? data) {
  if (data is Uint8List) return data;
  if (data is String) return base64Decode(data);
  if (data is List) return Uint8List.fromList([for (final b in data) asInt(b) ?? 0]);
  return Uint8List(0);
}

Future<Uint8List> _decodeLargeFileWindow(String data) => Isolate.run(() => base64Decode(data));
