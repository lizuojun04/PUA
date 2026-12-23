import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/l10n.dart';
import 'android_features.dart' show operatingSystemProvider;
import 'agent_workspace.dart';
import 'artifacts.dart';
import 'connection_state.dart';
import 'image_snapshots.dart';
import 'hosts_state.dart';

const maxRemoteArtifactBytes = 300 * 1024 * 1024;

const maxThumbnailBytes = 8 * 1024 * 1024;

class ArtifactError implements Exception {
  const ArtifactError(this.code);

  final String code;

  @override
  String toString() => 'ArtifactError($code)';
}

String artifactErrorText(Object error) {
  final code = switch (error) {
    ImageSnapshotMissing() => 'missing',
    ImageSnapshotTooLarge() => 'workspace-file/too-large',
    ArtifactError(:final code) => code,
    PlatformException(:final code) => code,
    DshRemoteException(:final code) => code,
    DshTransportException() || DshCarrierLostException() || DshClosedException() => 'offline',
    _ => '',
  };
  return switch (code) {
    'missing' || 'workspace-file/not-found' => appL10n.stateFileMissing,
    'no_app' => appL10n.stateFileNoApp,
    'permission' => appL10n.stateStoragePermission,
    'workspace-file/too-large' => appL10n.stateFileConnectionLimit,
    'unsupported' || 'workspace-file/unsupported' || 'workspace-file/not-allowed' => appL10n.stateFileReadUnsupported,
    'offline' => appL10n.commonEngineUnreachable,
    _ => appL10n.commonFailedTryAgain,
  };
}

class ArtifactFiles {
  ArtifactFiles({
    required this.connection,
    required this.channel,
    this.agentKey,
    Future<void> Function(ShareParams params)? share,
    Future<Directory> Function()? cacheRoot,
    ImageSnapshots? snapshots,
    String? operatingSystem,
  }) : _share = share ?? _systemShare,
       _cacheRoot = cacheRoot ?? getTemporaryDirectory,
       snapshots = snapshots ?? ImageSnapshots(root: cacheRoot),
       _operatingSystem = operatingSystem ?? Platform.operatingSystem;

  final HostConnection? connection;
  final FilesChannel channel;
  final String? Function(String id)? agentKey;
  final ImageSnapshots snapshots;
  final Future<void> Function(ShareParams params) _share;
  final Future<Directory> Function() _cacheRoot;
  final String _operatingSystem;

  static final _publishTails = <String, Future<void>>{};

  static Future<void> _serializePublish(String dirPath, Future<void> Function() action) {
    final run = (_publishTails[dirPath] ?? Future<void>.value()).then((_) => action());
    late final Future<void> tail;
    void release() {
      if (identical(_publishTails[dirPath], tail)) _publishTails.remove(dirPath);
    }

    tail = run.then<void>((_) => release(), onError: (Object _, StackTrace _) => release());
    _publishTails[dirPath] = tail;
    return run;
  }

  static Future<void> _systemShare(ShareParams params) async {
    await SharePlus.instance.share(params);
  }

  bool get isLocal => connection?.isLocal ?? false;

  bool get canFetch {
    final conn = connection;
    return conn != null && (conn.isLocal || conn.client.canReadFileBytes);
  }

  bool canFetchFor(String sessionId) =>
      sessionId.startsWith(agentWorkspacePrefix) ? connection != null && agentKey?.call(sessionId) != null : canFetch;

  bool canConvertOfficeFor(String sessionId) => !sessionId.startsWith(agentWorkspacePrefix) && canConvertOffice;

  bool get canConvertOffice => connection?.client.supportsEndpoint('officeKit/render') ?? false;

  Future<File> officePdf(String sessionId, Artifact artifact) async {
    final conn = connection;
    if (conn == null) throw const ArtifactError('offline');
    if (!canConvertOffice) throw const ArtifactError('unsupported');
    final client = conn.client;
    final stat = await client.statFile(sessionId, artifact.path);
    final root = await _cacheRoot();
    final key = _fnv('pdf\n${conn.hostId ?? conn.label}\n$sessionId\n${artifact.path}');
    final dir = Directory('${root.path}/artifacts/$key');
    final base = _safeName(artifact.name);
    final dot = base.lastIndexOf('.');
    final pdfName = '${dot > 0 ? base.substring(0, dot) : base}.pdf';
    final target = File('${dir.path}/$pdfName');
    final marker = File('${dir.path}/.version');
    if (target.existsSync() && await marker.exists()) {
      String? cachedVersion;
      try {
        cachedVersion = await marker.readAsString();
      } on FileSystemException {
        cachedVersion = null;
      }
      if (cachedVersion == stat.version) return target;
    }
    final rendered = await client.renderOfficePdf(sessionId, artifact.path);
    if (rendered.pdf.isEmpty) throw const ArtifactError('unsupported');
    await dir.create(recursive: true);
    final staging = await dir.createTemp('.part-');
    final part = File('${staging.path}/$pdfName');
    try {
      await part.writeAsBytes(rendered.pdf, flush: true);
      await _serializePublish(dir.path, () async {
        part.renameSync(target.path);
        await marker.writeAsString(stat.version);
      });
      return target;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<File> materialize(
    String sessionId,
    Artifact artifact, {
    void Function(double? progress)? onProgress,
    int maxBytes = maxRemoteArtifactBytes,
    bool asked = false,
  }) async {
    if (sessionId.startsWith(agentWorkspacePrefix)) {
      final key = agentKey?.call(sessionId);
      final client = connection?.client;
      if (client == null || key == null) throw const ArtifactError('offline');
      final channel = client.openAgentChannel();
      try {
        final source = AgentWorkspaceSource(channel, key, const Stream.empty());
        if (connection!.kind == HostRef.thisComputer.kind &&
            connection!.hostId == HostRef.thisComputer.id &&
            artifact.kind == ArtifactKind.video &&
            _operatingSystem == 'linux') {
          final first = await source.readWindow(artifact.path, length: 1);
          return File(first.absolutePath);
        }
        return await _materializeCurrent(
          sessionId,
          artifact,
          onProgress: onProgress,
          maxBytes: maxBytes,
          agent: source,
        );
      } finally {
        await channel.dispose();
      }
    }
    if (!artifact.snapshotImage || artifact.kind != ArtifactKind.image) {
      return _materializeCurrent(sessionId, artifact, onProgress: onProgress, maxBytes: maxBytes, asked: asked);
    }
    final conn = connection;
    if (conn == null) throw const ArtifactError('offline');
    final limit = maxBytes < 20 * 1024 * 1024 ? maxBytes : 20 * 1024 * 1024;
    return snapshots.get(
      host: imageSnapshotHost(conn),
      sessionId: sessionId,
      turn: artifact.turn,
      path: artifact.path,
      maxBytes: limit,
      load: () async {
        final bytes = BytesBuilder(copy: false);
        void append(List<int> chunk) {
          if (bytes.length + chunk.length > limit) throw const ImageSnapshotTooLarge();
          bytes.add(chunk);
        }

        final sessionCopy = conn.isLocal && _operatingSystem == 'ohos' && artifact.path.startsWith('/workspaces/');
        if (conn.isLocal && !sessionCopy) {
          final host = await channel.resolveGuest(artifact.path);
          if (host == null) throw const ArtifactError('missing');
          final file = File(host);
          if (await file.length() > limit) throw const ImageSnapshotTooLarge();
          await for (final chunk in file.openRead()) {
            append(chunk);
          }
        } else {
          if (!conn.client.canReadFileBytes) throw const ArtifactError('unsupported');
          await conn.client.readFile(
            sessionId,
            artifact.path,
            maxBytes: limit,
            onChunk: (chunk) async => append(chunk),
            onProgress: onProgress == null
                ? null
                : (received, total) => onProgress(total == null || total == 0 ? null : received / total),
          );
        }
        return bytes.takeBytes();
      },
    );
  }

  Future<File> _materializeCurrent(
    String sessionId,
    Artifact artifact, {
    void Function(double? progress)? onProgress,
    int maxBytes = maxRemoteArtifactBytes,
    bool asked = false,
    DshFileStat? prefetchedStat,
    AgentWorkspaceSource? agent,
  }) async {
    final conn = connection;
    if (conn == null) throw const ArtifactError('offline');
    final sessionCopy = conn.isLocal && _operatingSystem == 'ohos' && artifact.path.startsWith('/workspaces/');
    if (agent == null && conn.isLocal && !sessionCopy) {
      if (asked) {
        final stat = prefetchedStat ?? await conn.client.statFile(sessionId, artifact.path);
        if (stat.bytes != null && stat.bytes! > maxBytes) throw const ArtifactError('workspace-file/too-large');
      }
      final host = await channel.resolveGuest(artifact.path);
      if (host == null) throw const ArtifactError('missing');
      return File(host);
    }
    final client = conn.client;
    if (agent == null && !client.canReadFileBytes) throw const ArtifactError('unsupported');
    final stat = prefetchedStat ?? await (agent?.stat(artifact.path) ?? client.statFile(sessionId, artifact.path));
    if (stat.bytes != null && stat.bytes! > maxBytes) throw const ArtifactError('workspace-file/too-large');
    final root = await _cacheRoot();
    final key = _fnv('${conn.hostId ?? conn.label}\n$sessionId\n${artifact.path}');
    final dir = Directory('${root.path}/artifacts/$key');
    final target = File('${dir.path}/${_safeName(artifact.name)}');
    final marker = File('${dir.path}/.version');
    if (await target.exists() && await marker.exists()) {
      String? cachedVersion;
      try {
        cachedVersion = await marker.readAsString();
      } on FileSystemException {
        cachedVersion = null;
      }
      if (cachedVersion == stat.version) {
        if (await target.length() > maxBytes) throw const ArtifactError('workspace-file/too-large');
        return target;
      }
    }
    await dir.create(recursive: true);
    final staging = await dir.createTemp('.part-');
    final part = File('${staging.path}/${_safeName(artifact.name)}');
    var received = 0;
    try {
      final sink = await part.open(mode: FileMode.write);
      try {
        if (agent != null) {
          while (true) {
            final window = await agent.readWindow(artifact.path, offset: received, length: 256 * 1024);
            if (window.version != stat.version || (window.data.isEmpty && !window.eof)) {
              throw const ArtifactError('changed');
            }
            received += window.data.length;
            if (received > maxBytes) throw const ArtifactError('workspace-file/too-large');
            await sink.writeFrom(window.data);
            final total = window.bytes;
            onProgress?.call(
              window.eof
                  ? 1
                  : total == null || total == 0
                  ? null
                  : received / total,
            );
            if (window.eof) break;
          }
        } else {
          await client.readFile(
            sessionId,
            artifact.path,
            maxBytes: maxBytes,
            onChunk: (chunk) async {
              received += chunk.length;
              if (received > maxBytes) throw const ArtifactError('workspace-file/too-large');
              await sink.writeFrom(chunk);
            },
            onProgress: onProgress == null
                ? null
                : (received, total) => onProgress(total == null || total == 0 ? null : received / total),
          );
        }
        if (sessionCopy) await sink.flush();
      } finally {
        await sink.close();
      }
      await _serializePublish(dir.path, () async {
        await part.rename(target.path);
        await marker.writeAsString(stat.version);
      });
      return target;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<T> _fileAction<T>(
    String sessionId,
    Artifact artifact,
    Future<T> Function(File) action, {
    void Function(double?)? onProgress,
  }) async {
    final source = await materialize(sessionId, artifact, onProgress: onProgress);
    if (_operatingSystem != 'ohos' || !artifact.snapshotImage || artifact.kind != ArtifactKind.image) {
      return action(source);
    }
    final root = await _cacheRoot();
    await root.create(recursive: true);
    final directory = await root.createTemp('image-snapshot-export-');
    try {
      final file = await source.copy('${directory.path}/${_safeName(artifact.name)}');
      return await action(file);
    } finally {
      await directory.delete(recursive: true);
    }
  }

  Future<void> open(String sessionId, Artifact artifact, {bool chooser = false, void Function(double?)? onProgress}) =>
      _fileAction(
        sessionId,
        artifact,
        (file) => channel.open(file.path, name: artifact.name, mime: artifact.mimeType, chooser: chooser),
        onProgress: onProgress,
      );

  Future<void> share(String sessionId, Artifact artifact, {void Function(double?)? onProgress}) => _fileAction(
    sessionId,
    artifact,
    (file) => _share(
      ShareParams(
        files: [XFile(file.path, mimeType: artifact.mimeType, name: artifact.name)],
        fileNameOverrides: [artifact.name],
      ),
    ),
    onProgress: onProgress,
  );

  Future<String> saveToDownloads(String sessionId, Artifact artifact, {void Function(double?)? onProgress}) =>
      _fileAction(
        sessionId,
        artifact,
        (file) => channel.saveToDownloads(file.path, name: artifact.name, mime: artifact.mimeType),
        onProgress: onProgress,
      );

  Future<ImageProvider?> thumbnail(String sessionId, String path, {int? turn}) async {
    final artifact = Artifact(path: path, origin: ArtifactOrigin.linked, turn: turn ?? 0, snapshotImage: turn != null);
    if (artifact.kind != ArtifactKind.image || path.toLowerCase().endsWith('.svg')) {
      return null;
    }
    final conn = connection;
    if (conn == null) return null;
    DshFileStat? stat;
    final agent = sessionId.startsWith(agentWorkspacePrefix);
    if (!agent && !conn.isLocal && turn == null) {
      stat = await conn.client.statFile(sessionId, artifact.path);
      if ((stat.bytes ?? maxThumbnailBytes + 1) > maxThumbnailBytes) {
        return null;
      }
    }
    final file = !agent && !artifact.snapshotImage
        ? await _materializeCurrent(sessionId, artifact, maxBytes: maxThumbnailBytes, prefetchedStat: stat)
        : await materialize(sessionId, artifact, maxBytes: maxThumbnailBytes);
    if (artifact.snapshotImage) {
      if (await file.length() > maxThumbnailBytes) return null;
      return FileImage(file);
    }
    final fstat = await file.stat();
    if (fstat.size > maxThumbnailBytes) return null;
    final version = (stat != null && stat.version.isNotEmpty)
        ? stat.version
        : '${fstat.modified.microsecondsSinceEpoch}:${fstat.size}';
    return _VersionedFileImage(file, version: version);
  }
}

class _VersionedFileImage extends FileImage {
  const _VersionedFileImage(super.file, {required this.version});

  final String version;

  @override
  bool operator ==(Object other) =>
      other is _VersionedFileImage &&
      other.runtimeType == runtimeType &&
      other.file.path == file.path &&
      other.scale == scale &&
      other.version == version;

  @override
  int get hashCode => Object.hash(file.path, scale, version);

  @override
  String toString() => '_VersionedFileImage("${file.path}", scale: $scale, version: "$version")';
}

String _safeName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\x00-\x1f/\\:*?"<>|]'), '_').trim();
  if (cleaned == '.version') return 'file.version';
  return cleaned.isEmpty ? 'file' : _fitName(cleaned);
}

String _fitName(String name) {
  const max = 200;
  if (utf8.encode(name).length <= max) return name;
  final dot = name.lastIndexOf('.');
  final ext = dot > 0 && name.length - dot <= 16 ? name.substring(dot) : '';
  var room = max - utf8.encode(ext).length;
  final stem = StringBuffer();
  for (final rune in (ext.isEmpty ? name : name.substring(0, dot)).runes) {
    room -= utf8.encode(String.fromCharCode(rune)).length;
    if (room < 0) break;
    stem.writeCharCode(rune);
  }
  return '$stem$ext';
}

String _fnv(String text) {
  var hash = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

String imageSnapshotHost(HostConnection connection) => '${connection.kind.name}:${connection.hostId ?? ''}';

final artifactFilesProvider = Provider<ArtifactFiles>(
  (ref) => ArtifactFiles(
    connection: ref.watch(activeConnectionProvider).value,
    channel: ref.watch(filesChannelProvider),
    agentKey: (id) => ref.read(agentWorkspaceProvider(id))?.key,
    snapshots: ref.watch(imageSnapshotsProvider),
    operatingSystem: ref.watch(operatingSystemProvider),
  ),
);

final turnArtifactThumbnailProvider = FutureProvider.autoDispose.family<ImageProvider?, (String, String, int)>((
  ref,
  key,
) async {
  final (sessionId, path, turn) = key;
  try {
    return await ref.watch(artifactFilesProvider).thumbnail(sessionId, path, turn: turn);
  } catch (_) {
    return null;
  }
});

final artifactThumbnailProvider = FutureProvider.autoDispose.family<ImageProvider?, (String, String)>((ref, key) async {
  final (sessionId, path) = key;
  try {
    return await ref.watch(artifactFilesProvider).thumbnail(sessionId, path);
  } catch (_) {
    return null;
  }
});
