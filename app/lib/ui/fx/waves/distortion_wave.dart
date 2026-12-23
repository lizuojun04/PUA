// Portions derived from Libraries.dev Distortion waves (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/motion.dart';
import 'distortion_wave_style.dart';
import 'wave_stage.dart';

export 'distortion_wave_style.dart';

const _plainDuration = Duration(milliseconds: 300);

Duration _seconds(double s) => Duration(microseconds: (s * Duration.microsecondsPerSecond).round());

class DistortionWave extends StatefulWidget {
  const DistortionWave({
    super.key,
    required this.isRevealed,
    this.source,
    this.focus,
    this.style = DistortionWaveStyle.vertical,
    this.scrub,
    this.onFinish,
    required this.content,
    required this.revealed,
  });

  final bool isRevealed;

  final Rect? source;

  final Offset? focus;

  final DistortionWaveStyle style;

  final double? scrub;

  final VoidCallback? onFinish;

  final Widget content;

  final Widget revealed;

  static Future<void> precache() => WavePrograms.load();

  @override
  State<DistortionWave> createState() => _DistortionWaveState();
}

class _DistortionWaveState extends State<DistortionWave> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: widget.isRevealed ? 1 : 0)
    ..addStatusListener((_) => setState(() {}));
  WavePrograms? _programs = WavePrograms.ready;
  Offset? _heldFocus;
  var _atRest = true;
  var _run = 0;

  @override
  void initState() {
    super.initState();
    if (_programs == null) {
      unawaited(
        WavePrograms.load().then((programs) {
          if (mounted && programs != null) setState(() => _programs = programs);
        }),
      );
    }
  }

  @override
  void didUpdateWidget(DistortionWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRevealed != widget.isRevealed) _start(widget.isRevealed);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _start(bool revealing) {
    if (_atRest) _heldFocus = widget.focus;
    _atRest = false;
    final run = ++_run;
    final style = widget.style;
    final TickerFuture going;
    if (AppMotion.reduced(context)) {
      going = revealing
          ? _controller.animateTo(1, duration: _plainDuration)
          : _controller.animateBack(0, duration: _plainDuration);
    } else if (revealing) {
      going = _controller.animateTo(1, duration: _seconds(style.duration));
    } else {
      going = _controller.animateBack(0, duration: _seconds(style.duration / style.returnSpeed), curve: style.easing);
    }
    unawaited(
      going.then((_) {
        if (_run != run) return;
        _atRest = true;
        widget.onFinish?.call();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scrub = widget.scrub;
    final contentShown = scrub == null ? !_controller.isCompleted : scrub < 1;
    final revealedShown = scrub == null ? !_controller.isDismissed : scrub > 0;
    return WaveStage(
      progress: scrub == null ? _controller : AlwaysStoppedAnimation(scrub),
      style: widget.style,
      palette: widget.style.paletteFor(Theme.of(context).colorScheme),
      programs: _programs,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      source: widget.source,
      focus: scrub == null ? _heldFocus : widget.focus,
      plain: AppMotion.reduced(context),
      content: TickerMode(enabled: contentShown, child: widget.content),
      revealed: TickerMode(enabled: revealedShown, child: widget.revealed),
    );
  }
}

class DistortionWaveRoute<T> extends PageRoute<T> {
  DistortionWaveRoute({
    required this.builder,
    this.style = DistortionWaveStyle.vertical,
    this.source,
    this.focus,
    super.settings,
    super.fullscreenDialog,
  }) {
    unawaited(WavePrograms.load());
  }

  final WidgetBuilder builder;
  final DistortionWaveStyle style;

  final Rect? source;

  final Offset? focus;

  Route<dynamic>? _previous;
  late bool _plain;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _plain ? _plainDuration : _seconds(style.duration);

  @override
  Duration get reverseTransitionDuration => _plain ? _plainDuration : _seconds(style.duration / style.returnSpeed);

  bool get _plainNow => WavePrograms.ready == null || AppMotion.reduced(navigator!.context);

  @override
  AnimationController createAnimationController() {
    _plain = _plainNow;
    return super.createAnimationController();
  }

  @override
  bool didPop(T? result) {
    _plain = _plainNow;
    controller!.reverseDuration = reverseTransitionDuration;
    return super.didPop(result);
  }

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    _previous = previousRoute;
    super.didChangePrevious(previousRoute);
  }

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      Semantics(scopesRoute: true, explicitChildNodes: true, child: builder(context));

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _WaveRouteTransition(route: this, animation: animation, child: child);
}

class _WaveRouteTransition extends StatefulWidget {
  const _WaveRouteTransition({required this.route, required this.animation, required this.child});

  final DistortionWaveRoute<dynamic> route;
  final Animation<double> animation;
  final Widget child;

  @override
  State<_WaveRouteTransition> createState() => _WaveRouteTransitionState();
}

class _WaveRouteTransitionState extends State<_WaveRouteTransition> {
  late final _progress = _RouteProgress(widget.animation, widget.route.style.easing);

  ui.Image? _outgoing;
  var _cannotCapture = false;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
    _onStatus(widget.animation.status);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    _progress.dispose();
    _outgoing?.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (widget.route._plain) return;
    switch (status) {
      case AnimationStatus.forward || AnimationStatus.reverse:
        WidgetsBinding.instance.addPostFrameCallback((_) => _capture());
      case AnimationStatus.completed:
        final outgoing = _outgoing;
        if (outgoing == null) return;
        setState(() => _outgoing = null);
        outgoing.dispose();
      case AnimationStatus.dismissed:
        break;
    }
  }

  void _capture() {
    if (!mounted) return;
    final previous = widget.route._previous;
    final page = previous is PageRoute ? previous.subtreeContext?.findRenderObject() : null;
    setState(() {
      if (page is! RenderRepaintBoundary || !page.hasSize) {
        _cannotCapture = true;
        return;
      }
      _outgoing?.dispose();
      _outgoing = page.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    return WaveStage(
      progress: _progress,
      style: route.style,
      palette: route.style.paletteFor(Theme.of(context).colorScheme),
      programs: WavePrograms.ready,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      source: route.source,
      focus: route.focus,
      plain: route._plain || _cannotCapture,
      contentImage: _outgoing,
      revealed: widget.child,
      revealedLiveOnceCrossed: true,
    );
  }
}

class _RouteProgress extends Animation<double> with AnimationWithParentMixin<double> {
  _RouteProgress(this.parent, this.easing) {
    parent.addStatusListener(_onStatus);
  }

  @override
  final Animation<double> parent;
  final Curve easing;

  var _reversing = false;

  var _from = 0.0;
  var _start = 0.0;

  void _onStatus(AnimationStatus status) {
    final reversing = status == AnimationStatus.reverse;
    if (reversing == _reversing || status.isCompleted || status.isDismissed) return;
    _from = value;
    _start = parent.value;
    _reversing = reversing;
  }

  void dispose() => parent.removeStatusListener(_onStatus);

  @override
  double get value {
    final t = parent.value;
    if (_reversing) {
      if (_start <= 0) return 0;
      return _from * (1 - easing.transform(((_start - t) / _start).clamp(0.0, 1.0)));
    }
    if (_start >= 1) return 1;
    return _from + (1 - _from) * ((t - _start) / (1 - _start)).clamp(0.0, 1.0);
  }
}
