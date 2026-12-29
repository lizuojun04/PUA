import 'dart:io';

import '../desktop/linux_process.dart';

import 'dart:typed_data' show BytesBuilder;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/artifact_files.dart';
import '../state/agent_workspace.dart';
import 'clip_source.dart';
import '../state/artifacts.dart';

class MediaVideoChannel {
  const MediaVideoChannel([this.channel = const MethodChannel('dsh/media_video')]);
  final MethodChannel channel;

  static Future<void> _posterTail = Future<void>.value();

  Future<MediaVideoHandle> open(String path, {bool audio = false}) async {
    _localPath(path);
    final Map<String, dynamic>? value;
    try {
      value = await channel.invokeMapMethod<String, dynamic>('open', {'path': path, if (audio) 'audio': true});
    } on MissingPluginException {
      throw PlatformException(code: 'unsupported');
    }
    if (value == null) throw PlatformException(code: 'unsupported');
    return MediaVideoHandle(
      texture: (value['texture'] as num).toInt(),
      width: (value['width'] as num).toInt(),
      height: (value['height'] as num).toInt(),
      durationMs: (value['durationMs'] as num).toInt(),
      rotation: (value['rotation'] as num?)?.toInt() ?? 0,
      title: value['title'] as String?,
      artist: value['artist'] as String?,
      artwork: value['artwork'] as Uint8List?,
    );
  }

  Future<Uint8List?> poster(String path) {
    _localPath(path);
    final request = _posterTail.then((_) async {
      try {
        return await channel.invokeMethod<Uint8List>('poster', {'path': path});
      } on MissingPluginException {
        return null;
      }
    });
    _posterTail = request.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return request;
  }

  Future<ClipPoster> streamPoster(ClipSource source) {
    final next = _posterTail.then((_) async {
      if (Platform.isLinux) {
        final process = await LinuxProcess.start(
          'ffmpeg',
          [
            '-nostdin',
            '-hide_banner',
            '-threads',
            '2',
            '-filter_threads',
            '1',
            '-protocol_whitelist',
            'http,tcp',
            '-format_whitelist',
            'mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,gif',
            '-i',
            source.url,
            '-frames:v',
            '1',
            '-vf',
            r'scale=min(iw\,480):min(ih\,320):force_original_aspect_ratio=decrease',
            '-f',
            'image2pipe',
            '-c:v',
            'png',
            'pipe:1',
          ],
          includeParentEnvironment: false,
          environment: {'PATH': Platform.environment['PATH']!},
        );
        final data = process.stdout.fold(BytesBuilder(copy: false), (b, d) => b..add(d));
        final log = process.stderr.transform(const SystemEncoding().decoder).join();
        try {
          final status = await process.exitCode.timeout(const Duration(seconds: 15));
          final match = RegExp(r'Duration: (\d+):(\d+):([\d.]+)').firstMatch(await log);
          final ms = match == null
              ? null
              : ((int.parse(match[1]!) * 3600 + int.parse(match[2]!) * 60 + double.parse(match[3]!)) * 1000).round();
          if (status != 0) throw const ArtifactError('unsupported');
          return (bytes: (await data).takeBytes(), durationMs: ms);
        } finally {
          process.kill(ProcessSignal.sigkill);
        }
      }
      final result = await channel.invokeMapMethod<String, dynamic>('poster', {'path': source.url});
      if (result == null) throw const ArtifactError('unsupported');
      return (bytes: result['bytes'] as Uint8List, durationMs: result['durationMs'] as int?);
    });
    _posterTail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> play(int texture) => channel.invokeMethod<void>('play', {'texture': texture});
  Future<void> pause(int texture) => channel.invokeMethod<void>('pause', {'texture': texture});
  Future<void> seek(int texture, int positionMs) =>
      channel.invokeMethod<void>('seek', {'texture': texture, 'positionMs': positionMs});
  Future<void> close(int texture) => channel.invokeMethod<void>('close', {'texture': texture});

  Future<bool> speed(int texture, double speed) async {
    try {
      await channel.invokeMethod<void>('speed', {'texture': texture, 'speed': speed});
      return true;
    } on MissingPluginException {
      return false;
    }
  }

  Future<MediaVideoState> state(int texture) async {
    final value = await channel.invokeMapMethod<String, dynamic>('state', {'texture': texture});
    if (value == null) throw PlatformException(code: 'closed');
    return MediaVideoState(
      positionMs: (value['positionMs'] as num).toInt(),
      durationMs: (value['durationMs'] as num).toInt(),
      playing: value['playing'] == true,
    );
  }

  static void _localPath(String path) {
    if (RegExp(r'^http://127[.]0[.]0[.]1:[0-9]+/pua-media/[A-Za-z0-9_-]{32}$').hasMatch(path)) return;
    if (!path.startsWith('/') || Uri.tryParse(path)?.hasScheme == true) {
      throw ArgumentError.value(path, 'path', 'Expected an absolute local materialized file');
    }
  }
}

class MediaVideoHandle {
  const MediaVideoHandle({
    required this.texture,
    required this.width,
    required this.height,
    required this.durationMs,
    this.rotation = 0,
    this.title,
    this.artist,
    this.artwork,
  });
  final int texture;
  final int width;
  final int height;
  final int durationMs;
  final int rotation;

  final String? title;
  final String? artist;

  final Uint8List? artwork;
  double get aspectRatio => width > 0 && height > 0 ? width / height : 16 / 9;
}

class MediaVideoState {
  const MediaVideoState({required this.positionMs, required this.durationMs, required this.playing});
  final int positionMs;
  final int durationMs;
  final bool playing;
}

final mediaVideoChannelProvider = Provider<MediaVideoChannel>((ref) => const MediaVideoChannel());

final _posters = Expando<Map<(String, String), Future<ImageProvider?>>>();

Future<ImageProvider?> mediaVideoThumbnail(
  ArtifactFiles files,
  MediaVideoChannel video,
  String sessionId,
  MediaItem item,
) {
  final cache = _posters[files] ??= {};
  final key = (sessionId, item.path);
  if (cache[key] case final existing?) return existing;
  if (sessionId.startsWith(agentWorkspacePrefix) && !files.isLocal) {
    final future = workspacePoster(
      files,
      sessionId,
      item.path,
    ).then<ImageProvider?>((p) => MemoryImage(p.bytes), onError: (Object _) => null);
    cache[key] = future;
    future.then((v) {
      if (v == null && identical(cache[key], future)) cache.remove(key);
    });
    return future;
  }
  if (!files.isLocal) return Future.value(null);
  return cacheMediaVideoThumbnail(files, video, sessionId, item);
}

Future<ImageProvider?> cacheMediaVideoThumbnail(
  ArtifactFiles files,
  MediaVideoChannel video,
  String sessionId,
  MediaItem item, {
  File? materialized,
}) {
  final cache = _posters[files] ??= {};
  final key = (sessionId, item.path);
  if (cache[key] case final existing?) return existing;
  if (materialized == null && !files.isLocal) return Future.value(null);
  if (cache.length >= 24 && !cache.containsKey(key)) cache.remove(cache.keys.first);
  final future = () async {
    try {
      final file =
          materialized ??
          await files.materialize(sessionId, Artifact(path: item.path, origin: ArtifactOrigin.linked, turn: 0));
      final bytes = await video.poster(file.path);
      return bytes == null || bytes.isEmpty ? null : MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }();
  cache[key] = future;
  future.then((value) {
    if (value == null && identical(cache[key], future)) cache.remove(key);
  });
  return future;
}

const mediaSpeeds = [1.0, 1.25, 1.5, 2.0, 0.5, 0.75];

double nextMediaSpeed(double speed) {
  final at = mediaSpeeds.indexOf(speed);
  return mediaSpeeds[(at + 1) % mediaSpeeds.length];
}

String mediaSpeedLabel(double speed) {
  final text = speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '$text×';
}

String mediaVideoTime(int milliseconds) {
  final seconds = milliseconds < 0 ? 0 : milliseconds ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
