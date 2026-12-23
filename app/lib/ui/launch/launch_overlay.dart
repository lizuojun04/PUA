import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../launch/custom_launch.dart';
import '../../launch/launch_media.dart';
import '../../launch/launch_motion.dart';
import '../../launch/launch_state.dart';
import '../../launch/whale_motion.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/app_info.dart';
import '../theme/theme.dart';
import 'whale_painter.dart';

class LaunchLayer extends StatelessWidget {
  const LaunchLayer({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<LaunchController?>(
    valueListenable: LaunchController.active,
    builder: (context, controller, _) {
      if (controller == null) return const SizedBox.shrink();
      final overlay = LaunchOverlay(key: ObjectKey(controller), controller: controller);
      return controller.snapshot.coldEngine ? _EngineWatch(controller: controller, child: overlay) : overlay;
    },
  );
}

class LaunchUnder extends StatefulWidget {
  const LaunchUnder({super.key, required this.child});

  final Widget child;

  static bool covers(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Covered>()?.covered ?? false;

  @override
  State<LaunchUnder> createState() => _LaunchUnderState();
}

class _Covered extends InheritedWidget {
  const _Covered({required this.covered, required super.child});

  final bool covered;

  @override
  bool updateShouldNotify(_Covered old) => old.covered != covered;
}

class _LaunchUnderState extends State<LaunchUnder> {
  LaunchController? _controller;

  @override
  void initState() {
    super.initState();
    _controller = LaunchController.active.value?..addListener(_changed);
    LaunchController.active.addListener(_follow);
  }

  void _follow() {
    final next = LaunchController.active.value;
    if (next == _controller) return;
    _controller?.removeListener(_changed);
    _controller = next?..addListener(_changed);
    _changed();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    LaunchController.active.removeListener(_follow);
    _controller?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phase = _controller?.phase;
    final covered = phase == LaunchPhase.cover || phase == LaunchPhase.playing;
    return _Covered(
      covered: covered,
      child: Offstage(offstage: covered, child: widget.child),
    );
  }
}

class _EngineWatch extends ConsumerWidget {
  const _EngineWatch({required this.controller, required this.child});

  final LaunchController controller;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(localRuntimeProvider.select((s) => s.status.phase == RuntimePhase.running));
    if (running) {
      SchedulerBinding.instance.addPostFrameCallback((_) => controller.engineReady());
    }
    return child;
  }
}

class LaunchOverlay extends StatefulWidget {
  const LaunchOverlay({super.key, required this.controller, this.reduceMotion});

  final LaunchController controller;

  final bool? reduceMotion;

  static const skipKey = ValueKey('launch-skip');

  static const whaleKey = ValueKey('launch-whale');

  @override
  State<LaunchOverlay> createState() => _LaunchOverlayState();
}

class _LaunchOverlayState extends State<LaunchOverlay> with TickerProviderStateMixin {
  late final AnimationController _play = AnimationController(vsync: this, duration: WhaleMotion.total);
  late final AnimationController _custom = AnimationController(vsync: this, duration: LaunchMotion.customIn);
  late final AnimationController _leave = AnimationController(vsync: this, duration: LaunchMotion.leave);
  late final Animation<double> _shown = ReverseAnimation(CurvedAnimation(parent: _leave, curve: AppMotion.std));
  late final Animation<double> _customShown = CurvedAnimation(parent: _custom, curve: AppMotion.std);
  bool _mediaPlaying = false;
  bool _hushed = false;
  WhaleScene? _whale;

  LaunchController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_sync);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _c.firstFrame();
      if (_c.phase != LaunchPhase.cover) _sync();
    });
  }

  @override
  void didUpdateWidget(LaunchOverlay old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_sync);
    _play.dispose();
    _custom.dispose();
    _leave.dispose();
    _whale?.dispose();
    super.dispose();
  }

  bool get _reduced => widget.reduceMotion ?? AppMotion.reduced(context);

  bool get _systemReduced =>
      widget.reduceMotion ?? WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;

  void _sync() {
    if (!mounted) return;
    switch (_c.phase) {
      case LaunchPhase.cover:
        break;
      case LaunchPhase.gone:
        _hush();
      case LaunchPhase.playing:
        if (_c.showsCustom) {
          _startCustom();
        } else if (!_reduced && !_play.isAnimating && _play.value == 0) {
          unawaited(_play.forward().then((_) => _c.motionDone()));
          if (!_c.launchFelt) {
            _c.launchFelt = true;
            unawaited(Feel.launch());
          }
        }
      case LaunchPhase.leaving:
        if (_leave.isAnimating || _leave.isCompleted) break;
        _play.stop();
        _hush();
        if (_reduced) {
          _c.gone();
        } else {
          unawaited(_leave.forward().then((_) => _c.gone()));
        }
    }
    setState(() {});
  }

  void _hush() {
    if (_hushed || !_c.launchFelt || _play.value >= 1) return;
    _hushed = true;
    Feel.hush(Cue.launch);
  }

  void _startCustom() {
    final media = _c.media;
    if (media == null || _mediaPlaying) return;
    _mediaPlaying = true;
    if (_systemReduced) {
      _custom.value = 1;
      _c.mediaFinished();
    } else {
      media.play(
        onDone: () {
          _c.mediaFinished();
          _c.motionDone();
        },
      );
      unawaited(_custom.forward());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_c.phase == LaunchPhase.gone) return const SizedBox.shrink();
    final reduced = _c.showsCustom ? _systemReduced : _reduced;
    if (_c.reduced != reduced) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _c.reduced = reduced;
        _sync();
      });
    }
    final snapshot = _c.snapshot;
    final media = MediaQuery.of(context);
    final square = _c.iconSquare(media.size, media.devicePixelRatio);
    final leaving = _c.phase == LaunchPhase.leaving;
    final cover = _c.phase == LaunchPhase.cover;
    final custom = _c.custom;
    final whale = !cover && !_c.showsCustom && !reduced;
    final scene = whale
        ? (_whale ??= WhaleScene(
            dark: snapshot.dark,
            icon: _c.systemIcon ? snapshot.icon : null,
            text: Theme.of(context).textTheme.bodyMedium,
          ))
        : null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(snapshot.dark ? Brightness.dark : Brightness.light),
      child: IgnorePointer(
        ignoring: leaving,
        child: FadeTransition(
          opacity: _shown,
          child: Semantics(
            container: true,
            label: AppInfo.name,
            child: BlockSemantics(
              child: GestureDetector(
                key: LaunchOverlay.skipKey,
                behavior: HitTestBehavior.opaque,
                onTap: _c.skip,
                child: Material(
                  type: MaterialType.transparency,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      LaunchBackground(snapshot: snapshot),
                      if (scene != null)
                        RepaintBoundary(
                          child: CustomPaint(
                            key: LaunchOverlay.whaleKey,
                            painter: WhalePainter(scene: scene, cover: square, progress: _play),
                          ),
                        )
                      else
                        LaunchMark(
                          snapshot: snapshot,
                          icon: square,
                          iconOpacity: _c.systemIcon
                              ? 1
                              : cover || _c.showsCustom
                              ? 0
                              : 1,
                        ),
                      if (custom != null && _c.media != null)
                        FadeTransition(
                          opacity: _customShown,
                          child: CustomLaunchView(custom: custom, media: _c.media!, dark: snapshot.dark),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LaunchBackground extends StatelessWidget {
  const LaunchBackground({super.key, required this.snapshot});

  final LaunchSnapshot snapshot;

  @override
  Widget build(BuildContext context) => snapshot.flat
      ? ColoredBox(color: snapshot.background)
      : DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [snapshot.background, snapshot.backgroundBottom],
            ),
          ),
        );
}

class LaunchMark extends StatelessWidget {
  const LaunchMark({super.key, required this.snapshot, required this.icon, this.iconOpacity = 1});

  final LaunchSnapshot snapshot;

  final Rect icon;

  final double iconOpacity;

  static const iconKey = ValueKey('launch-icon');

  @override
  Widget build(BuildContext context) {
    final image = snapshot.icon;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fromRect(
          rect: icon,
          child: Opacity(
            opacity: iconOpacity,
            child: CustomPaint(key: iconKey, painter: image == null || iconOpacity == 0 ? null : _IconPainter(image)),
          ),
        ),
      ],
    );
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.image);

  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Offset.zero & size,
    Paint()..filterQuality = FilterQuality.medium,
  );

  @override
  bool shouldRepaint(_IconPainter old) => old.image != image;
}

class CustomLaunchView extends StatelessWidget {
  const CustomLaunchView({super.key, required this.custom, required this.media, required this.dark});

  final CustomLaunch custom;
  final LaunchMedia media;

  final bool dark;

  static const margin = 40.0;

  @override
  Widget build(BuildContext context) {
    final size = media.size;
    final picture = SizedBox(width: size.width, height: size.height, child: media.view());
    return ColoredBox(
      color: custom.background(dark: dark),
      child: switch (custom.fit) {
        LaunchFit.fill => ClipRect(
          child: custom.zoom <= 1
              ? FittedBox(
                  fit: BoxFit.cover,
                  alignment: Alignment(custom.alignX.clamp(-1.0, 1.0), custom.alignY.clamp(-1.0, 1.0)),
                  child: picture,
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final screen = constraints.biggest;
                    if (screen.isEmpty || size.isEmpty) {
                      return FittedBox(fit: BoxFit.cover, child: picture);
                    }
                    final scale = math.max(screen.width / size.width, screen.height / size.height);
                    final z = custom.zoom.clamp(1.0, CustomLaunch.maxZoom);
                    final width = size.width * scale * z;
                    final height = size.height * scale * z;
                    return OverflowBox(
                      alignment: Alignment(custom.alignX.clamp(-1.0, 1.0), custom.alignY.clamp(-1.0, 1.0)),
                      minWidth: width,
                      maxWidth: width,
                      minHeight: height,
                      maxHeight: height,
                      child: FittedBox(fit: BoxFit.fill, child: picture),
                    );
                  },
                ),
        ),
        LaunchFit.center => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(margin),
            child: Center(
              child: FittedBox(fit: BoxFit.contain, child: picture),
            ),
          ),
        ),
      },
    );
  }
}
