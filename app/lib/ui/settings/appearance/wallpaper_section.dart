import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../performance/performance_state.dart';
import '../../../state/wallpaper_state.dart';
import '../../../wallpaper/custom_wallpaper.dart';
import '../../../wallpaper/wallpaper_frames.dart';
import '../../../wallpaper/wallpaper_look.dart';
import '../../../wallpaper/wallpaper_render.dart';
import '../../../wallpaper/wallpaper_video.dart';
import '../../common/brief_notice.dart';
import '../../common/expand_reveal.dart';
import '../../common/pressable.dart';
import '../../launch/launch_overlay.dart' show LaunchUnder;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../../wallpaper/wallpaper_backdrop.dart';
import '../../wallpaper/wallpaper_editor_page.dart';
import '../../wallpaper/wallpaper_preview_page.dart';
import '../settings_widgets.dart';
import 'appearance_page.dart' show PickerGrid;
import 'launch_screen_section.dart' show LaunchScreenPicker;

class WallpaperSection extends ConsumerStatefulWidget {
  const WallpaperSection({super.key});

  @override
  ConsumerState<WallpaperSection> createState() => _WallpaperSectionState();
}

class _WallpaperSectionState extends ConsumerState<WallpaperSection> {
  bool _busy = false;

  CustomWallpaper? _draft;

  double? _volume;

  ui.Image? _thumb;
  (CustomWallpaper, WallpaperFrame)? _thumbFor;
  bool _broken = false;
  bool _baking = false;
  (CustomWallpaper, WallpaperFrame)? _next;

  @override
  void dispose() {
    _thumb?.dispose();
    super.dispose();
  }

  double _density(BuildContext context) => math.min(1.0, 0.3 * MediaQuery.devicePixelRatioOf(context));

  void _want(CustomWallpaper wallpaper, WallpaperFrame frame) {
    final key = (wallpaper, frame);
    if (_thumbFor == key && (_thumb != null || _broken)) return;
    if (_baking) {
      _next = key;
      return;
    }
    unawaited(_bake(key));
  }

  WallpaperFrame _onDevice(WallpaperFrame frame) =>
      frame.copyWith(lightweight: ref.read(performanceDefaultsProvider).lightweight);

  Future<void> _bake((CustomWallpaper, WallpaperFrame) key) async {
    _baking = true;
    final density = _density(context);
    final image = await ref
        .read(wallpaperRendererProvider)
        .bake(key.$1, key.$2, density: density, moving: _onDevice(key.$2).plays(key.$1));
    _baking = false;
    if (!mounted) {
      image?.dispose();
      return;
    }
    setState(() {
      _thumb?.dispose();
      _thumb = image;
      _thumbFor = key;
      _broken = image == null;
    });
    final next = _next;
    _next = null;
    if (next != null && next != key) _want(next.$1, next.$2);
  }

  Future<void> _choose() async {
    if (_busy) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final videos = ref.read(wallpaperImportProvider).videos;
    setState(() => _busy = true);
    LaunchImportProblem? problem;
    try {
      problem = await ref.read(customWallpaperProvider.notifier).choose();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    final text = switch (problem) {
      null => l10n.wallpaperChanged,
      LaunchImportProblem.cancelled => null,
      LaunchImportProblem.unavailable => l10n.wallpaperUnavailable,
      LaunchImportProblem.tooLarge => l10n.wallpaperTooLarge,
      LaunchImportProblem.overLimit => l10n.wallpaperOverLimit,
      LaunchImportProblem.unsupported => videos ? l10n.wallpaperUnsupportedMedia : l10n.wallpaperUnsupported,
      LaunchImportProblem.unreadable => l10n.wallpaperUnreadable,
    };
    if (text != null) messenger?.showBriefNotice(text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final stored = ref.watch(customWallpaperProvider).value;
    final notifier = ref.read(customWallpaperProvider.notifier);
    final wallpaper = _draft ?? stored;
    final on = stored != null && stored.on;
    final brightness = Theme.of(context).brightness;
    final frame = WallpaperBackdrop.frameOf(context);
    if (wallpaper != null) _want(wallpaper.copyWith(volume: 0), frame);
    final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
    final onDevice = frame.copyWith(lightweight: lightweight);
    final visible =
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        TickerMode.valuesOf(context).enabled &&
        !LaunchUnder.covers(context);
    BackdropLive? miniLive;
    BackdropVideo? miniVideo;
    if (wallpaper != null && on && !_broken && onDevice.plays(wallpaper) && visible) {
      final window = wallpaper.window(frame.size);
      final normalized = Rect.fromLTRB(
        window.left / wallpaper.width,
        window.top / wallpaper.height,
        window.right / wallpaper.width,
        window.bottom / wallpaper.height,
      );
      final look = frame.look;
      final sigma = WallpaperBake.sigmaOf(wallpaper, onDevice);
      final tone = wallpaper.toneFor(look.brightness).clamp(0.0, 1.0) * WallpaperBake.maxTone;
      if (wallpaper.video) {
        final clip = ref.watch(wallpaperVideoProvider(wallpaper.path))..volume = _volume ?? 0;
        miniVideo = BackdropVideo(
          clip: clip,
          size: Size(wallpaper.width.toDouble(), wallpaper.height.toDouble()),
          window: normalized,
          veilTop: look.veilTop,
          veilBottom: look.veilBottom,
          sigma: sigma,
          tone: tone,
        );
      } else {
        miniLive = BackdropLive(
          frames: ref.watch(pictureFramesProvider(WallpaperBake.motionSource(wallpaper))),
          window: normalized,
          veilTop: look.veilTop,
          veilBottom: look.veilBottom,
          sigma: sigma,
          tone: tone,
        );
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WallpaperPicker(
          custom: stored,
          thumb: wallpaper == null ? null : _thumb,
          live: miniLive,
          video: miniVideo,
          broken: _broken,
          busy: _busy,
          onDefault: () => unawaited(notifier.use(false)),
          onCustom: stored == null ? () => unawaited(_choose()) : () => unawaited(notifier.use(true)),
        ),
        ExpandReveal(
          open: on,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: [
              SettingsTile(
                key: const ValueKey('wallpaper-frame'),
                title: l10n.wallpaperFrame,
                onTap: stored == null ? null : () => unawaited(showWallpaperEditor(context, stored)),
              ),
              WallpaperSliderRow(
                key: const ValueKey('wallpaper-blur'),
                title: l10n.wallpaperBlur,
                value: wallpaper?.blur ?? CustomWallpaper.defaultBlur,
                onChanged: (v) => setState(() => _draft = (_draft ?? stored)?.copyWith(blur: v)),
                onChangeEnd: (v) {
                  setState(() => _draft = null);
                  unawaited(notifier.setBlur(v));
                },
              ),
              WallpaperSliderRow(
                key: const ValueKey('wallpaper-tone'),
                title: brightness == Brightness.dark ? l10n.wallpaperDim : l10n.wallpaperLighten,
                value: wallpaper?.toneFor(brightness) ?? CustomWallpaper.defaultLighten,
                onChanged: (v) => setState(() => _draft = (_draft ?? stored)?.withTone(brightness, v)),
                onChangeEnd: (v) {
                  setState(() => _draft = null);
                  unawaited(notifier.setTone(brightness, v));
                },
              ),
              SettingsSwitchTile(
                key: const ValueKey('wallpaper-guard'),
                title: l10n.wallpaperGuard,
                subtitle: stored != null && stored.guard && onDevice.plays(stored)
                    ? l10n.wallpaperGuardMotionHint
                    : l10n.wallpaperGuardHint,
                value: stored?.guard ?? true,
                onChanged: (v) => unawaited(notifier.setGuard(v)),
              ),
              if (stored != null && (stored.video || onDevice.playable(stored)))
                SettingsSwitchTile(
                  key: const ValueKey('wallpaper-play'),
                  title: stored.video ? l10n.wallpaperPlayVideo : l10n.wallpaperPlay,
                  subtitle: stored.video ? l10n.wallpaperPlayVideoHint : l10n.wallpaperPlayHint,
                  value: stored.play,
                  onChanged: (v) => unawaited(notifier.setPlay(v)),
                ),
              if (stored != null && stored.video && stored.audio)
                WallpaperSliderRow(
                  key: const ValueKey('wallpaper-volume'),
                  title: l10n.wallpaperVolume,
                  value: _volume ?? stored.volume,
                  onChanged: (v) => setState(() => _volume = v),
                  onChangeEnd: (v) {
                    setState(() => _volume = null);
                    unawaited(notifier.setVolume(v));
                  },
                ),
              SettingsTile(
                key: const ValueKey('wallpaper-replace'),
                title: ref.read(wallpaperImportProvider).videos ? l10n.wallpaperReplaceMedia : l10n.wallpaperReplace,
                onTap: _busy ? null : () => unawaited(_choose()),
              ),
            ],
          ),
        ),
        SettingsTile(
          key: const ValueKey('wallpaper-preview'),
          title: l10n.wallpaperPreview,
          onTap: () => unawaited(showWallpaperPreview(context)),
        ),
      ],
    );
  }
}

typedef WallpaperSliderRow = SettingsSliderTile;

class WallpaperPicker extends StatelessWidget {
  const WallpaperPicker({
    super.key,
    required this.custom,
    required this.thumb,
    required this.onDefault,
    required this.onCustom,
    this.live,
    this.video,
    this.broken = false,
    this.busy = false,
  });

  final CustomWallpaper? custom;

  final ui.Image? thumb;

  final BackdropLive? live;
  final BackdropVideo? video;

  final bool broken;

  final bool busy;
  final VoidCallback onDefault;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final on = custom != null && custom!.on;
    final aspect = LaunchScreenPicker.aspectFor(MediaQuery.sizeOf(context));
    const room = LaunchScreenPicker.room;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PickerGrid.inset - room,
        PickerGrid.inset - room,
        PickerGrid.inset - room,
        PickerGrid.inset,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inner = constraints.maxWidth - 2 * room;
          final width = (inner - 2 * PickerGrid.gap) / 3;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WallpaperPhone(
                key: const ValueKey('wallpaper-default'),
                label: l10n.wallpaperDefault,
                width: width,
                aspect: aspect,
                selected: !on,
                onTap: onDefault,
                child: const _Screen(child: AppBackdrop(child: _ChatSketch())),
              ),
              const SizedBox(width: PickerGrid.gap - 2 * room),
              WallpaperPhone(
                key: const ValueKey('wallpaper-custom'),
                label: l10n.wallpaperCustom,
                width: width,
                aspect: aspect,
                selected: on,
                onTap: onCustom,
                child: _CustomMini(custom: custom, thumb: thumb, live: live, video: video, broken: broken, busy: busy),
              ),
            ],
          );
        },
      ),
    );
  }
}

class WallpaperPhone extends StatelessWidget {
  const WallpaperPhone({
    super.key,
    required this.label,
    required this.width,
    required this.aspect,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String label;
  final double width;
  final double aspect;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const room = LaunchScreenPicker.room;
    const radius = BorderRadius.all(Radius.circular(LaunchScreenPicker.radius));
    final quick = AppMotion.of(context, AppMotion.quick);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: SizedBox(
          width: width + 2 * room,
          child: Column(
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: selected ? 1 : 0),
                duration: quick,
                curve: AppMotion.std,
                builder: (context, t, child) => CustomPaint(
                  foregroundPainter: _Ring(scheme.primary.withValues(alpha: t)),
                  child: child,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(room),
                  child: SizedBox(
                    width: width,
                    height: width / aspect,
                    child: ClipRSuperellipse(
                      borderRadius: radius,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          child,
                          DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: RoundedSuperellipseBorder(
                                borderRadius: radius,
                                side: BorderSide(color: scheme.outlineVariant, width: 0.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: PickerGrid.labelGap - room),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedDefaultTextStyle(
                  duration: quick,
                  style: PickerGrid.labelStyle(context, selected: selected),
                  child: Text(label, textAlign: TextAlign.center, maxLines: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    const w = LaunchScreenPicker.ring;
    final rect = (Offset.zero & size).deflate(w / 2);
    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndRadius(
        rect,
        const Radius.circular(LaunchScreenPicker.radius + LaunchScreenPicker.room - w / 2),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.color != color;
}

class _Screen extends StatelessWidget {
  const _Screen({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(width: screen.width, height: screen.height, child: child),
    );
  }
}

class _CustomMini extends StatelessWidget {
  const _CustomMini({
    required this.custom,
    required this.thumb,
    required this.live,
    required this.video,
    required this.broken,
    required this.busy,
  });

  final CustomWallpaper? custom;
  final ui.Image? thumb;
  final BackdropLive? live;
  final BackdropVideo? video;
  final bool broken;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final custom = this.custom;
    final thumb = this.thumb;
    final live = this.live;
    final video = this.video;
    final Widget body;
    if (custom == null) {
      body = ColoredBox(
        color: scheme.surfaceContainerHigh,
        child: Center(
          child: busy ? const SizedBox.shrink() : Icon(AppIcons.addImage, size: 24, color: scheme.onSurfaceVariant),
        ),
      );
    } else if (broken) {
      body = ColoredBox(
        color: scheme.surfaceContainerHigh,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              context.l10n.wallpaperBroken,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
            ),
          ),
        ),
      );
    } else if (thumb == null && video == null) {
      body = ColoredBox(color: custom.edge == null ? scheme.surfaceContainerHigh : Color(custom.edge!));
    } else {
      final theme = Theme.of(context);
      body = _Screen(
        child: Theme(
          data: custom.guard ? WallpaperLook.of(context).guardTheme(theme) : theme,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumb != null)
                RawImage(image: thumb, fit: BoxFit.cover, filterQuality: FilterQuality.medium)
              else
                ColoredBox(color: custom.edge == null ? scheme.surfaceContainerHigh : Color(custom.edge!)),
              if (live != null) BackdropLiveView(live: live),
              if (video != null) BackdropClipView(video: video),
              const _ChatSketch(),
            ],
          ),
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        body,
        if (busy)
          ColoredBox(
            color: scheme.surface.withValues(alpha: 0.6),
            child: const Center(
              child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
      ],
    );
  }
}

class _ChatSketch extends StatelessWidget {
  const _ChatSketch();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CustomPaint(
      size: Size.infinite,
      painter: _SketchPainter(
        surfaces: DshSurfaces.of(context),
        ink: theme.colorScheme.onSurface.withValues(alpha: theme.brightness == Brightness.dark ? 0.5 : 0.42),
        faint: DshColors.of(context).textTertiary.withValues(alpha: 0.5),
        accent: theme.colorScheme.primary,
        padding: MediaQuery.viewPaddingOf(context),
      ),
    );
  }
}

class _SketchPainter extends CustomPainter {
  _SketchPainter({
    required this.surfaces,
    required this.ink,
    required this.faint,
    required this.accent,
    required this.padding,
  });

  final DshSurfaces surfaces;
  final Color ink;
  final Color faint;
  final Color accent;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final glass = Paint()..color = surfaces.chrome.fill;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = surfaces.chrome.hairline;
    RRect pill(Rect r) => RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide / 2));
    void chrome(RRect r) => canvas
      ..drawRRect(r, glass)
      ..drawRRect(r, edge);
    void line(double x, double y, double width, double height, Color color) =>
        canvas.drawRRect(pill(Rect.fromLTWH(x, y, width, height)), Paint()..color = color);

    final top = padding.top + 6;
    chrome(pill(Rect.fromLTWH(12, top, 44, 44)));
    chrome(pill(Rect.fromLTWH(64, top, w * 0.46, 44)));
    line(80, top + 12, w * 0.28, 9, ink);
    line(80, top + 26, w * 0.14, 7, faint);
    chrome(pill(Rect.fromLTWH(w - 12 - 44, top, 44, 44)));

    final bubbleTop = top + 44 + 60;
    final bubble = RRect.fromRectAndRadius(
      Rect.fromLTWH(w - 16 - w * 0.6, bubbleTop, w * 0.6, 64),
      const Radius.circular(22),
    );
    canvas.drawRRect(bubble, Paint()..color = surfaces.userBubble);
    line(bubble.left + 18, bubbleTop + 18, w * 0.42, 10, ink);
    line(bubble.left + 18, bubbleTop + 36, w * 0.26, 10, ink);
    final reply = bubbleTop + 64 + 40;
    for (final (i, f) in const [0.82, 0.88, 0.76, 0.52].indexed) {
      line(16, reply + i * 26, (w - 32) * f, 11, ink);
    }
    line(16, reply + 4 * 26 + 8, w * 0.18, 8, faint);

    final composer = pill(Rect.fromLTWH(12, h - padding.bottom - 12 - 52, w - 24, 52));
    chrome(composer);
    line(composer.left + 22, composer.center.dy - 5, w * 0.36, 10, faint);
    canvas.drawCircle(Offset(composer.right - 26, composer.center.dy), 18, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_SketchPainter old) =>
      old.surfaces != surfaces ||
      old.ink != ink ||
      old.faint != faint ||
      old.accent != accent ||
      old.padding != padding;
}
