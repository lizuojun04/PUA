import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/l10n.dart';
import '../theme/motion.dart';

class ProgressHalo extends StatefulWidget {
  const ProgressHalo({
    super.key,
    this.value,
    this.size = 168,
    this.strokeWidth = 4,
    this.color,
    this.child,
    this.builder,
  });

  final double? value;
  final double size;
  final double strokeWidth;

  final Color? color;

  final Widget? child;

  final ValueWidgetBuilder<double>? builder;

  @override
  State<ProgressHalo> createState() => _ProgressHaloState();
}

class _ProgressHaloState extends State<ProgressHalo> with TickerProviderStateMixin {
  static const _defaultInterval = 0.5;

  static const _paceShare = 0.85;

  static const _finish = 0.3;
  static const _back = 0.25;
  static const _quickest = 1.0;

  static const _slowest = 0.05;

  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  late final AnimationController _burst = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  late final ValueNotifier<double> _shown = ValueNotifier(_target);
  late final Ticker _follow = createTicker(_tick);
  Duration _lastTick = Duration.zero;

  double _rate = 0;
  double _interval = _defaultInterval;
  Duration? _lastAt;

  double get _target => widget.value?.clamp(0.0, 1.0) ?? 0;

  Duration? get _frameTime {
    final binding = SchedulerBinding.instance;
    return binding.schedulerPhase == SchedulerPhase.idle ? null : binding.currentFrameTimeStamp;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ProgressHalo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _retarget(oldWidget.value?.clamp(0.0, 1.0));
    _sync();
  }

  void _retarget(double? previous) {
    final now = _frameTime;
    final next = widget.value?.clamp(0.0, 1.0);
    if (next == null || previous == null || next < previous) {
      _rate = 0;
      _interval = _defaultInterval;
      if (next == null) _shown.value = 0;
    } else if ((_lastAt, now) case (final at?, final now?)) {
      final seconds = (now - at).inMicroseconds / Duration.microsecondsPerSecond;
      if (seconds > 0.05 && seconds < 5) {
        final pace = (next - previous) / seconds;
        _rate = _rate == 0 ? pace : _rate + 0.3 * (pace - _rate);
        _interval += 0.3 * (seconds.clamp(0.2, 1.2) - _interval);
      }
    }
    _lastAt = now;
  }

  void _sync() {
    final reduced = AppMotion.reduced(context);
    if (reduced) {
      _breath
        ..stop()
        ..value = 0.5;
      _spin.stop();
      _follow.stop();
      _shown.value = _target;
      return;
    }
    if (!_breath.isAnimating) _breath.repeat(reverse: true);
    if (widget.value == null) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
    if (widget.value != null && _shown.value != _target && !_follow.isActive) {
      _lastTick = Duration.zero;
      _follow.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    final target = _target;
    final gap = target - _shown.value;
    if (widget.value == null || gap == 0) {
      _follow.stop();
      return;
    }
    final double speed;
    if (gap < 0) {
      speed = math.max(-gap / _back, _quickest);
    } else if (target >= 1) {
      speed = math.max(gap / _finish, _quickest);
    } else {
      speed = math.max(math.max(_rate * _paceShare, gap / _interval), _slowest);
    }
    final step = speed * dt;
    _shown.value = gap > 0 ? math.min(target, _shown.value + step) : math.max(target, _shown.value - step);
    if (_shown.value >= 1) _burst.forward(from: 0);
  }

  @override
  void dispose() {
    _follow.dispose();
    _shown.dispose();
    _breath.dispose();
    _spin.dispose();
    _burst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final color = widget.color ?? scheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final builder = widget.builder;
    return Semantics(
      label: l10n.botsProgress,
      value: widget.value == null ? null : '${(widget.value!.clamp(0.0, 1.0) * 100).round()}%',
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _HaloPainter(
              value: widget.value == null ? null : _shown,
              spin: _spin,
              breath: _breath,
              burst: _burst,
              color: color,
              glowAlpha: isDark ? 0.20 : 0.24,
              strokeWidth: widget.strokeWidth,
            ),
            child: Center(
              child: builder == null
                  ? widget.child
                  : ValueListenableBuilder<double>(valueListenable: _shown, builder: builder, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

class _HaloPainter extends CustomPainter {
  _HaloPainter({
    required this.value,
    required this.spin,
    required this.breath,
    required this.burst,
    required this.color,
    required this.glowAlpha,
    required this.strokeWidth,
  }) : super(repaint: Listenable.merge([breath, spin, burst, ?value]));

  final ValueListenable<double>? value;
  final Animation<double> spin;
  final Animation<double> breath;

  final Animation<double> burst;
  final Color color;
  final double glowAlpha;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - strokeWidth) / 2 - 8;
    final breath = Curves.easeInOut.transform(this.breath.value);
    final bursting = burst.value > 0 && burst.value < 1;
    final out = bursting ? Curves.easeOutCubic.transform(burst.value) : 1.0;

    final glowRadius = radius * (1.30 + 0.08 * breath);
    final glow = glowAlpha * (0.5 + 0.5 * breath + 0.6 * (1 - out));
    canvas.drawCircle(
      center,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: glow),
            color.withValues(alpha: glow * 0.55),
            color.withValues(alpha: 0),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: center, radius: glowRadius)),
    );

    if (bursting) {
      canvas.drawCircle(
        center,
        radius * (1 + 0.32 * out),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(strokeWidth * (1.5 - out), 0.5)
          ..color = color.withValues(alpha: 0.45 * (1 - out))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
      );
    }

    final ring = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = color.withValues(alpha: 0.14),
    );

    final double start;
    final double sweep;
    if (value case final v?) {
      start = -math.pi / 2;
      sweep = 2 * math.pi * v.value;
    } else {
      start = -math.pi / 2 + 2 * math.pi * spin.value;
      sweep = math.pi / 2;
    }
    if (sweep <= 0) return;
    const turn = 2 * math.pi;
    final whole = Curves.easeIn.transform(((sweep / turn - 0.93) / 0.07).clamp(0.0, 1.0));
    Shader along(double head, double pad) {
      final from = math.min(pad, (turn - sweep) / 2) / turn;
      final length = math.max(sweep, 0.05 * turn) / turn;
      final tail = color.withValues(alpha: head * whole);
      return SweepGradient(
        colors: [tail, tail, color.withValues(alpha: head * (0.6 + 0.4 * whole)), color.withValues(alpha: head)],
        stops: [0, from, math.min(from + 0.3 * length, 1), math.min(from + length, 1)],
        transform: GradientRotation(start - from * turn),
      ).createShader(ring);
    }

    final blur = strokeWidth * 1.4 + 1.5 * breath;
    canvas.drawArc(
      ring,
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth * 2
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur)
        ..shader = along(0.18 + 0.16 * breath, (strokeWidth + 3 * blur) / radius),
    );
    canvas.drawArc(
      ring,
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..shader = along(1, strokeWidth / radius),
    );

    if (sweep >= 2 * math.pi) return;
    final head = center + Offset(math.cos(start + sweep), math.sin(start + sweep)) * radius;
    canvas.drawCircle(
      head,
      strokeWidth * (1.6 + 0.6 * breath),
      Paint()
        ..color = color.withValues(alpha: 0.30 + 0.25 * breath)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, strokeWidth * 1.4),
    );
  }

  @override
  bool shouldRepaint(_HaloPainter old) =>
      old.value != value ||
      old.spin != spin ||
      old.breath != breath ||
      old.burst != burst ||
      old.color != color ||
      old.glowAlpha != glowAlpha ||
      old.strokeWidth != strokeWidth;
}
