import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../launch/custom_launch.dart' show CustomLaunch, LaunchMediaKind;
import '../launch/launch_import.dart';
import '../plugins/native/native_file_platform.dart';
import 'custom_wallpaper.dart';

export '../launch/launch_import.dart' show LaunchImportProblem;

class WallpaperImport {
  WallpaperImport({
    NativeFilePlatform? platform,
    ClipProber? probeClip,
    Future<Directory> Function()? directory,
    DateTime Function()? now,
    bool? videos,
  }) : directory = directory ?? wallpaperDirectory,
       _launch = LaunchImport(
         platform: platform,
         probeClip: probeClip,
         directory: directory ?? wallpaperDirectory,
         now: now,
         maxBytes: (videos ?? videosHere) ? CustomWallpaper.maxVideoBytes : CustomWallpaper.maxBytes,
         pictureLimit: CustomWallpaper.maxBytes,
         videos: videos ?? videosHere,
         action: 'wallpaper',
       );

  static bool get videosHere => Platform.operatingSystem != 'ohos';

  final Future<Directory> Function() directory;
  final LaunchImport _launch;

  bool get videos => _launch.videos;

  static Future<Directory> wallpaperDirectory() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/wallpaper').create(recursive: true);
  }

  Future<(CustomWallpaper?, LaunchImportProblem?)> pick({CustomWallpaper? previous}) async {
    final (launch, problem) = await _launch.pick();
    return _adopt(launch, problem, previous);
  }

  Future<(CustomWallpaper?, LaunchImportProblem?)> keep(Stream<List<int>> bytes, {CustomWallpaper? previous}) async {
    final (launch, problem) = await _launch.keep(bytes);
    return _adopt(launch, problem, previous);
  }

  Future<(CustomWallpaper?, LaunchImportProblem?)> _adopt(
    CustomLaunch? launch,
    LaunchImportProblem? problem,
    CustomWallpaper? previous,
  ) async {
    if (launch == null) return (null, problem ?? LaunchImportProblem.unreadable);
    final animated = launch.kind == LaunchMediaKind.animation;
    final poster = launch.kind == LaunchMediaKind.video ? launch.poster : null;
    final wallpaper =
        previous?.replacedBy(
          path: launch.path,
          width: launch.width,
          height: launch.height,
          edge: launch.edge,
          animated: animated,
          poster: poster,
          audio: launch.audio,
        ) ??
        CustomWallpaper(
          path: launch.path,
          width: launch.width,
          height: launch.height,
          edge: launch.edge,
          animated: animated,
          poster: poster,
          audio: launch.audio,
        );
    return (wallpaper, null);
  }

  static Future<void> removeFile(String path) async {
    try {
      final f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }

  static Future<void> removeFiles(CustomWallpaper wallpaper, {CustomWallpaper? kept}) async {
    for (final path in wallpaper.files) {
      if (kept?.files.contains(path) ?? false) continue;
      await removeFile(path);
    }
  }
}
