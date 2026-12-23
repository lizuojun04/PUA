import 'dart:ui' as ui;
import 'dart:ui' show Brightness;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../performance/performance_state.dart';
import '../wallpaper/custom_wallpaper.dart';
import '../wallpaper/wallpaper_import.dart';
import '../wallpaper/wallpaper_render.dart';

export '../wallpaper/wallpaper_import.dart' show LaunchImportProblem;

final wallpaperImportProvider = Provider<WallpaperImport>((ref) => WallpaperImport());

final wallpaperRendererProvider = Provider<WallpaperRenderer>((ref) {
  final renderer = WallpaperRenderer();
  ref.onDispose(renderer.release);
  return renderer;
});

final customWallpaperProvider = AsyncNotifierProvider<CustomWallpaperController, CustomWallpaper?>(
  CustomWallpaperController.new,
);

class CustomWallpaperController extends AsyncNotifier<CustomWallpaper?> {
  int _nextPick = 0;
  int _latestAcceptedPick = 0;
  int _useRevision = 0;
  bool _customSelected = true;
  Future<void> _pendingSave = Future.value();

  @override
  Future<CustomWallpaper?> build() => CustomWallpaper.load();

  Future<LaunchImportProblem?> choose() async {
    final pick = ++_nextPick;
    final useAtStart = _useRevision;
    if (!state.hasValue) await _current;
    final (wallpaper, problem) = await ref.read(wallpaperImportProvider).pick();
    if (wallpaper == null) return problem ?? LaunchImportProblem.unreadable;
    final current = state.value;
    if (pick < _latestAcceptedPick) {
      await WallpaperImport.removeFiles(wallpaper, kept: current);
      return LaunchImportProblem.cancelled;
    }
    _latestAcceptedPick = pick;
    final selected = wallpaper.copyWith(
      blur: current?.blur,
      lighten: current?.lighten,
      dim: current?.dim,
      guard: current?.guard,
      play: current?.play,
      on: useAtStart == _useRevision || _customSelected,
    );
    try {
      if (!await _store(selected)) return LaunchImportProblem.unreadable;
    } on Object {
      return LaunchImportProblem.unreadable;
    }
    if (current != null) await WallpaperImport.removeFiles(current, kept: selected);
    return null;
  }

  Future<CustomWallpaper?> get _current async {
    if (state.hasValue) return state.value;
    try {
      return await future;
    } catch (_) {
      return null;
    }
  }

  Future<void> use(bool custom) async {
    _useRevision++;
    _customSelected = custom;
    final current = state.hasValue ? state.value : await _current;
    if (current == null || current.on == custom) return;
    await _store(current.copyWith(on: custom));
  }

  Future<void> frame({required double zoom, required double alignX, required double alignY}) async {
    final current = await _current;
    if (current == null) return;
    await _store(
      current.copyWith(
        zoom: zoom.clamp(1.0, CustomWallpaper.maxZoom),
        alignX: alignX.clamp(-1.0, 1.0),
        alignY: alignY.clamp(-1.0, 1.0),
      ),
    );
  }

  Future<void> setBlur(double blur) async {
    final current = await _current;
    if (current == null || current.blur == blur) return;
    await _store(current.copyWith(blur: blur.clamp(0.0, 1.0)));
  }

  Future<void> setTone(Brightness brightness, double tone) async {
    final current = await _current;
    if (current == null || current.toneFor(brightness) == tone) return;
    await _store(current.withTone(brightness, tone.clamp(0.0, 1.0)));
  }

  Future<void> setGuard(bool guard) async {
    final current = await _current;
    if (current == null || current.guard == guard) return;
    await _store(current.copyWith(guard: guard));
  }

  Future<void> setVolume(double volume) async {
    final current = await _current;
    if (current == null || current.volume == volume) return;
    await _store(current.copyWith(volume: volume.clamp(0.0, 1.0)));
  }

  Future<void> setPlay(bool play) async {
    final current = await _current;
    if (current == null || current.play == play) return;
    await _store(current.copyWith(play: play));
  }

  Future<bool> _store(CustomWallpaper wallpaper) {
    final save = _pendingSave.then((_) => CustomWallpaper.save(wallpaper));
    _pendingSave = save.then<void>((_) {}, onError: (Object _) {});
    state = AsyncData(wallpaper);
    return save;
  }
}

final wallpaperImageProvider = FutureProvider.autoDispose.family<ui.Image?, WallpaperFrame>((ref, frame) async {
  final CustomWallpaper? wallpaper;
  try {
    wallpaper = await ref.watch(customWallpaperProvider.selectAsync((w) => w?.copyWith(volume: 0)));
  } catch (_) {
    return null;
  }
  if (wallpaper == null || !wallpaper.on) return null;
  final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
  final on = frame.copyWith(lightweight: lightweight);
  final image = await ref.read(wallpaperRendererProvider).bake(wallpaper, on, moving: on.plays(wallpaper));
  if (!ref.mounted) {
    image?.dispose();
    return null;
  }
  if (image != null) ref.onDispose(image.dispose);
  return image;
});

final _sceneRendererProvider = Provider.autoDispose<WallpaperRenderer>((ref) {
  final renderer = WallpaperRenderer();
  ref.onDispose(renderer.release);
  return renderer;
});

final sceneImageProvider = FutureProvider.autoDispose.family<ui.Image?, (CustomWallpaper, WallpaperFrame)>((
  ref,
  key,
) async {
  final (picture, frame) = key;
  final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
  final on = frame.copyWith(lightweight: lightweight);
  final image = await ref.watch(_sceneRendererProvider).bake(picture.copyWith(guard: true), on);
  if (!ref.mounted) {
    image?.dispose();
    return null;
  }
  if (image != null) ref.onDispose(image.dispose);
  return image;
});
