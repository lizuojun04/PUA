import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;

import 'motion.dart';
import 'palette.dart';
import 'shapes.dart';
import 'sheet_recede.dart';
import 'surfaces.dart';

class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder() : _duration = AppMotion.push;

  const AppPageTransitionsBuilder.instant() : _duration = Duration.zero;

  const AppPageTransitionsBuilder.fluid() : _duration = AppMotion.pushFluid;

  final Duration _duration;

  @override
  Duration get transitionDuration => _duration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      (context, animation, secondaryAnimation, allowSnapshotting, child) =>
          _Recede(animation: secondaryAnimation, linear: false, child: child ?? const SizedBox.shrink());

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final linear = route.popGestureInProgress;
    final origin = CardOrigin._claim(route);
    return _BackGesture(
      route: route,
      child: SheetRecedePage(
        child: _Recede(
          animation: secondaryAnimation,
          linear: linear,
          route: route,
          child: origin == null
              ? _PushIn(animation: animation, linear: linear, child: child)
              : _CardMorph(animation: animation, linear: linear, origin: origin, child: child),
        ),
      ),
    );
  }
}

class CardOrigin {
  CardOrigin._(this.rect, this.radius, this.source);

  final Rect rect;
  final double radius;

  final Route<dynamic>? source;

  static CardOrigin? _pending;
  static final _claims = Expando<_Claim>('CardOrigin.claims');
  static final _covers = Expando<int>('CardOrigin.covers');

  static void remember(BuildContext card, {double radius = AppShape.lg}) {
    if (!AppMotion.fluid(card)) return;
    final box = card.findRenderObject();
    final frame = Navigator.maybeOf(card)?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || frame is! RenderBox) return;
    _pending = CardOrigin._(box.localToGlobal(Offset.zero, ancestor: frame) & box.size, radius, ModalRoute.of(card));
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _pending = null)
      ..ensureVisualUpdate();
  }

  static CardOrigin? _claim(PageRoute<dynamic> route) {
    final known = _claims[route];
    if (known != null) return known.origin;
    final pending = _pending;
    final origin = pending != null && route.isCurrent && !identical(route, pending.source) ? pending : null;
    _claims[route] = _Claim(origin);
    if (origin != null) {
      _pending = null;
      final source = origin.source;
      if (source != null) {
        _covers[source] = (_covers[source] ?? 0) + 1;
        route.completed.whenComplete(() => _covers[source] = (_covers[source] ?? 1) - 1);
      }
    }
    return origin;
  }

  static bool _covered(Route<dynamic>? route) => route != null && (_covers[route] ?? 0) > 0;
}

class _Claim {
  const _Claim(this.origin);
  final CardOrigin? origin;
}

class _CardMorph extends StatefulWidget {
  const _CardMorph({required this.animation, required this.linear, required this.origin, required this.child});

  final Animation<double> animation;
  final bool linear;
  final CardOrigin origin;
  final Widget child;

  @override
  State<_CardMorph> createState() => _CardMorphState();
}

class _CardMorphState extends State<_CardMorph> {
  static const _fadeBy = 0.3;

  late CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _curved = _curve();
  }

  CurvedAnimation _curve() => CurvedAnimation(
    parent: widget.animation,
    curve: widget.linear ? Curves.linear : AppMotion.std,
    reverseCurve: widget.linear ? Curves.linear : AppMotion.std.flipped,
  );

  @override
  void didUpdateWidget(_CardMorph old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation || old.linear != widget.linear) {
      _curved.dispose();
      _curved = _curve();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dim = dark ? 0.32 : 0.10;
    final surfaces = Theme.of(context).extension<DshSurfaces>();
    final veil = dark || surfaces == null ? Colors.black : NeutralTones.forAccent(surfaces.accent).scrim;
    final origin = widget.origin;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return AnimatedBuilder(
          animation: _curved,
          child: widget.child,
          builder: (context, child) {
            final t = _curved.value.clamp(0.0, 1.0);
            final rect = Rect.lerp(origin.rect, Offset.zero & size, t)!;
            final scale = rect.width / size.width;
            return Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: ColoredBox(color: veil.withValues(alpha: dim * t)),
                ),
                Transform(
                  transform: Matrix4.identity()
                    ..translateByDouble(rect.left, rect.top, 0, 1)
                    ..scaleByDouble(scale, scale, 1, 1),
                  child: ClipRRect(
                    clipBehavior: t < 1 ? Clip.antiAlias : Clip.none,
                    clipper: _PageCut(height: rect.height / scale, radius: origin.radius * (1 - t) / scale),
                    child: Opacity(opacity: (t / _fadeBy).clamp(0.0, 1.0), alwaysIncludeSemantics: true, child: child),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PageCut extends CustomClipper<RRect> {
  const _PageCut({required this.height, required this.radius});

  final double height;
  final double radius;

  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(Offset.zero & Size(size.width, height), Radius.circular(radius));

  @override
  bool shouldReclip(_PageCut old) => old.height != height || old.radius != radius;
}

class _PushIn extends StatefulWidget {
  const _PushIn({required this.animation, required this.linear, required this.child});

  final Animation<double> animation;
  final bool linear;
  final Widget child;

  @override
  State<_PushIn> createState() => _PushInState();
}

class _PushInState extends State<_PushIn> {
  late CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _curved = _curve();
  }

  CurvedAnimation _curve() => CurvedAnimation(
    parent: widget.animation,
    curve: widget.linear ? Curves.linear : AppMotion.glide,
    reverseCurve: widget.linear ? Curves.linear : AppMotion.glide.flipped,
  );

  @override
  void didUpdateWidget(_PushIn old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation || old.linear != widget.linear) {
      _curved.dispose();
      _curved = _curve();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = Theme.of(context).extension<DshSurfaces>();
    final edgeInk = dark || surfaces == null ? Colors.black : NeutralTones.forAccent(surfaces.accent).shadowInk;
    final position = Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(_curved);
    return SlideTransition(
      position: position,
      textDirection: Directionality.of(context),
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.passthrough,
        children: [
          widget.child,
          PositionedDirectional(
            start: -14,
            width: 14,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: FadeTransition(
                opacity: _curved,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.centerStart,
                      end: AlignmentDirectional.centerEnd,
                      colors: [
                        edgeInk.withValues(alpha: 0),
                        edgeInk.withValues(alpha: dark ? 0.22 : 0.06),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Recede extends StatefulWidget {
  const _Recede({required this.animation, required this.linear, required this.child, this.route});

  final Animation<double> animation;
  final bool linear;
  final Widget child;
  final PageRoute<dynamic>? route;

  @override
  State<_Recede> createState() => _RecedeState();
}

class _RecedeState extends State<_Recede> {
  late CurvedAnimation _curved;

  final _snapshot = SnapshotController();
  bool _fluid = false;

  @override
  void initState() {
    super.initState();
    _curved = _curve();
    widget.animation.addStatusListener(_syncSnapshot);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fluid = AppMotion.fluid(context);
    _syncSnapshot(widget.animation.status);
  }

  void _syncSnapshot(AnimationStatus status) {
    _snapshot.allowSnapshotting = !kIsWeb && _fluid && status.isAnimating && (widget.route?.allowSnapshotting ?? true);
  }

  CurvedAnimation _curve() => CurvedAnimation(
    parent: widget.animation,
    curve: widget.linear ? Curves.linear : AppMotion.glide,
    reverseCurve: widget.linear ? Curves.linear : AppMotion.glide.flipped,
  );

  @override
  void didUpdateWidget(_Recede old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      old.animation.removeStatusListener(_syncSnapshot);
      widget.animation.addStatusListener(_syncSnapshot);
      _syncSnapshot(widget.animation.status);
    }
    if (old.animation != widget.animation || old.linear != widget.linear) {
      _curved.dispose();
      _curved = _curve();
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_syncSnapshot);
    _snapshot.dispose();
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = Theme.of(context).extension<DshSurfaces>();
    final veil = dark || surfaces == null ? Colors.black : NeutralTones.forAccent(surfaces.accent).scrim;
    final Animation<double> motion = CardOrigin._covered(widget.route) ? kAlwaysDismissedAnimation : _curved;
    return SlideTransition(
      position: Tween<Offset>(begin: Offset.zero, end: const Offset(-0.25, 0)).animate(motion),
      textDirection: Directionality.of(context),
      transformHitTests: false,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          SnapshotWidget(controller: _snapshot, mode: SnapshotMode.permissive, autoresize: true, child: widget.child),
          Positioned.fill(
            child: IgnorePointer(
              child: FadeTransition(
                opacity: motion,
                child: ColoredBox(color: veil.withValues(alpha: dark ? 0.32 : 0.10)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BackGesture extends StatefulWidget {
  const _BackGesture({required this.route, required this.child});

  final PageRoute<dynamic> route;
  final Widget child;

  @override
  State<_BackGesture> createState() => _BackGestureState();
}

class _BackGestureState extends State<_BackGesture> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _edge = 20.0;
  static const _minFlingVelocity = 1.0;

  late final AnimationController _settle = AnimationController(vsync: this);
  HorizontalDragGestureRecognizer? _drag;

  double? _progress;

  NavigatorState? _gestureNavigator;

  PageRoute<dynamic> get _route => widget.route;

  bool get _canGesture => _gestureNavigator == null && _route.isCurrent && _route.popGestureEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settle.addListener(() {
      if (_route.isCurrent) {
        _route.handleUpdateBackGestureProgress(progress: _settle.value);
      }
      if (_settle.value == 0 && _settle.isAnimating) _settle.stop();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final navigator = _gestureNavigator;
    _gestureNavigator = null;
    _progress = null;
    _drag?.dispose();
    _settle.dispose();
    if (navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted) navigator.didStopUserGesture();
      });
    }
    super.dispose();
  }


  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !_canGesture || _progress != null) {
      return false;
    }
    _gestureNavigator = _route.navigator;
    _route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    _route.handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);
  }

  @override
  void handleCancelBackGesture() {
    if (_gestureNavigator == null) return;
    _gestureNavigator = null;
    _route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    if (_gestureNavigator == null) return;
    _gestureNavigator = null;
    _route.handleCommitBackGesture();
  }


  void _onPointerDown(PointerDownEvent event) {
    if (!_canGesture || _settle.isAnimating) return;
    (_drag ??= HorizontalDragGestureRecognizer(debugOwner: this)
          ..onStart = _onStart
          ..onUpdate = _onUpdate
          ..onEnd = _onEnd
          ..onCancel = _onCancel)
        .addPointer(event);
  }

  double get _width => context.size?.width ?? MediaQuery.sizeOf(context).width;

  double _sign() => Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  void _onStart(DragStartDetails details) {
    if (!_canGesture) return;
    _progress = 1;
    _gestureNavigator = _route.navigator;
    _route.handleStartBackGesture(progress: 1);
  }

  void _onUpdate(DragUpdateDetails details) {
    final progress = _progress;
    if (progress == null) return;
    final next = (progress - _sign() * details.primaryDelta! / _width).clamp(0.0, 1.0);
    _progress = next;
    _route.handleUpdateBackGestureProgress(progress: next);
  }

  void _onEnd(DragEndDetails details) {
    final progress = _progress;
    if (progress == null) return;
    final velocity = _sign() * details.velocity.pixelsPerSecond.dx / _width;
    final leave = velocity.abs() >= _minFlingVelocity ? velocity > 0 : progress < 0.5;
    _finish(from: progress, leave: leave, velocity: -velocity);
  }

  void _onCancel() {
    final progress = _progress;
    if (progress != null) _finish(from: progress, leave: false);
  }

  void _finish({required double from, required bool leave, double velocity = 0}) {
    final target = leave ? 0.0 : 1.0;
    _settle.value = from;
    void done() {
      _progress = null;
      if (!mounted) return;
      if (leave) {
        handleCommitBackGesture();
      } else {
        handleCancelBackGesture();
      }
    }

    if (AppMotion.reduced(context) || from == target) {
      if (_route.isCurrent) {
        _route.handleUpdateBackGestureProgress(progress: target);
      }
      done();
      return;
    }
    _settle
        .animateWith(AppMotion.settle(AppMotion.sheetSpring, from, target, velocity, landing: !leave))
        .whenCompleteOrCancel(done);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context);
    final edge = _edge + (Directionality.of(context) == TextDirection.rtl ? inset.right : inset.left);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        PositionedDirectional(
          start: 0,
          width: edge,
          top: 0,
          bottom: 0,
          child: Listener(onPointerDown: _onPointerDown, behavior: HitTestBehavior.translucent),
        ),
      ],
    );
  }
}
