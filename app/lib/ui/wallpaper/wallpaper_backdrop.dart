import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../performance/performance_state.dart';
import '../../state/wallpaper_state.dart';
import '../../wallpaper/custom_wallpaper.dart';
import '../../wallpaper/wallpaper_frames.dart';
import '../../wallpaper/wallpaper_look.dart';
import '../../wallpaper/wallpaper_render.dart';
import '../../wallpaper/wallpaper_video.dart';
import '../chat/chat_header.dart' show ChatHeader;
import '../launch/launch_overlay.dart' show LaunchUnder;
import '../theme/theme.dart';

class WallpaperBackdrop extends ConsumerStatefulWidget {
  const WallpaperBackdrop({super.key, required this.child}) : scene = false, picture = null;

  const WallpaperBackdrop.scene({super.key, required this.picture, required this.child}) : scene = true;

  final Widget child;

  final bool scene;
  final CustomWallpaper? picture;

  static const composerZone = 96.0;

  static WallpaperFrame frameOf(BuildContext context) {
    final padding = MediaQuery.viewPaddingOf(context);
    return WallpaperFrame(
      size: MediaQuery.sizeOf(context),
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      look: WallpaperLook.of(context),
      top: padding.top + ChatHeader.barHeightOf(context) + 8,
      bottom: padding.bottom + composerZone,
      motion: !MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  ConsumerState<WallpaperBackdrop> createState() => _WallpaperBackdropState();
}

class _WallpaperBackdropState extends ConsumerState<WallpaperBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, duration: AppMotion.standard, value: 1)
    ..addStatusListener(_faded);

  ui.Image? _taken;
  ui.Image? _image;
  ui.Image? _from;
  bool _fading = false;

  CustomWallpaper? _shown;

  ThemeData? _theme;
  bool? _themeGuarded;
  ThemeData? _wallpaperTheme;

  @override
  void dispose() {
    _fade.dispose();
    _image?.dispose();
    _from?.dispose();
    super.dispose();
  }

  void _take(ui.Image? next, [CustomWallpaper? of, bool skipFade = false]) {
    _shown = next == null ? null : of;
    if (identical(next, _taken)) return;
    _taken = next;
    _from?.dispose();
    _from = _image;
    _image = next?.clone();
    if (skipFade || MediaQuery.disableAnimationsOf(context) || (_from == null && _image == null)) {
      _from?.dispose();
      _from = null;
      _fading = false;
      _fade.value = 1;
      return;
    }
    _fading = true;
    _fade.forward(from: 0);
  }

  void _faded(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_fading || !mounted) return;
    setState(() {
      _from?.dispose();
      _from = null;
      _fading = false;
    });
  }

  BackdropLive _live(CustomWallpaper wallpaper, WallpaperFrame frame) {
    final window = wallpaper.window(frame.size);
    final look = frame.look;
    return BackdropLive(
      frames: ref.watch(pictureFramesProvider(WallpaperBake.motionSource(wallpaper))),
      window: Rect.fromLTRB(
        window.left / wallpaper.width,
        window.top / wallpaper.height,
        window.right / wallpaper.width,
        window.bottom / wallpaper.height,
      ),
      veilTop: look.veilTop,
      veilBottom: look.veilBottom,
      sigma: WallpaperBake.sigmaOf(wallpaper, frame),
      tone: wallpaper.toneFor(look.brightness).clamp(0.0, 1.0) * WallpaperBake.maxTone,
    );
  }

  BackdropVideo _video(CustomWallpaper wallpaper, WallpaperFrame frame) {
    final clip = ref.watch(wallpaperVideoProvider(wallpaper.path))..volume = wallpaper.volume;
    final window = wallpaper.window(frame.size);
    final look = frame.look;
    return BackdropVideo(
      clip: clip,
      size: Size(wallpaper.width.toDouble(), wallpaper.height.toDouble()),
      window: Rect.fromLTRB(
        window.left / wallpaper.width,
        window.top / wallpaper.height,
        window.right / wallpaper.width,
        window.bottom / wallpaper.height,
      ),
      veilTop: look.veilTop,
      veilBottom: look.veilBottom,
      sigma: WallpaperBake.sigmaOf(wallpaper, frame),
      tone: wallpaper.toneFor(look.brightness).clamp(0.0, 1.0) * WallpaperBake.maxTone,
    );
  }

  @override
  Widget build(BuildContext context) {
    final frame = WallpaperBackdrop.frameOf(context);
    final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final stored = highContrast || widget.scene ? null : ref.watch(customWallpaperProvider).value;
    final activeWallpaper = stored != null && stored.on ? stored : null;
    final on = frame.copyWith(lightweight: lightweight);
    final visible = TickerMode.valuesOf(context).enabled && !LaunchUnder.covers(context);
    BackdropVideo? video;
    if (highContrast) {
      _take(null);
    } else if (widget.scene) {
      final scene = widget.picture;
      if (scene == null) {
        _take(null);
      } else {
        final baked = ref.watch(sceneImageProvider((scene, frame)));
        if (!baked.isLoading) _take(baked.value);
      }
    } else {
      final baked = ref.watch(wallpaperImageProvider(frame));
      final bakedFailed = !baked.isLoading && baked.value == null;
      final motion = activeWallpaper != null && !bakedFailed && on.plays(activeWallpaper) && visible;
      if (motion && activeWallpaper.video) {
        video = _video(activeWallpaper, on);
      } else if (motion) {
        ref.watch(pictureFramesProvider(WallpaperBake.motionSource(activeWallpaper)));
      }
      if (!baked.isLoading) {
        _take(baked.value, stored, video != null && video.clip.texture != null);
      }
    }
    final shown = _shown;
    final live = shown != null && !shown.video && on.plays(shown) && visible ? _live(shown, on) : null;
    final picture = _image == null && !_fading && video == null
        ? null
        : BackdropPicture(
            image: _image,
            from: _from,
            fade: _fading ? _fade : kAlwaysCompleteAnimation,
            live: live,
            video: video,
          );
    final theme = Theme.of(context);
    final videoShowing = video != null && video.clip.texture != null;
    final hasBackdrop = _image != null || videoShowing;
    final guardSource = videoShowing ? (activeWallpaper ?? shown) : (shown ?? activeWallpaper);
    final guard = hasBackdrop && (guardSource?.guard ?? true);
    if (hasBackdrop && (!identical(theme, _theme) || _themeGuarded != guard)) {
      _theme = theme;
      _themeGuarded = guard;
      _wallpaperTheme = wallpaperThemeFor(guard ? frame.look.guardTheme(theme) : theme, guarded: guard);
    }
    return AppBackdrop(
      picture: picture,
      child: Theme(data: hasBackdrop ? _wallpaperTheme! : theme, child: widget.child),
    );
  }
}

@visibleForTesting
ThemeData wallpaperThemeFor(ThemeData theme, {bool guarded = true}) {
  final surfaces = theme.extension<DshSurfaces>();
  if (surfaces == null) return theme;
  final pack = theme.extension<DshThemeStyle>()?.pack;
  final overrides = pack == null
      ? null
      : (theme.brightness == Brightness.dark ? pack.palette.dark : pack.palette.light);
  final next = surfaces.forWallpaper(theme.brightness, preserveCardFill: overrides?.cardFill != null, guarded: guarded);
  return theme.copyWith(
    extensions: [
      for (final e in theme.extensions.values)
        if (e is! DshSurfaces) e,
      next,
    ],
  );
}
