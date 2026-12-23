import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../speech/call/voice_call.dart';

@immutable
class CallPalette {
  const CallPalette._({required this.tones, required this.field, required this.light});

  factory CallPalette.of(ColorScheme scheme, {required bool light}) {
    final base = HSLColor.fromColor(scheme.primary);
    final hue = base.hue;
    final sat = (base.saturation * 0.62).clamp(0.28, 0.5);
    final l = light ? 0.7 : 0.74;
    Color tone(double shift, double s, double lightness) =>
        HSLColor.fromAHSL(1, (hue + shift) % 360, s.clamp(0.0, 1.0), lightness.clamp(0.0, 1.0)).toColor();
    return CallPalette._(
      tones: [
        tone(-34, sat * 0.9, l + 0.05),
        tone(-12, sat, l),
        tone(0, sat * 1.1, l - 0.05),
        tone(16, sat, l + 0.02),
        tone(38, sat * 0.85, l + 0.07),
      ],
      field: light ? tone(0, 0.28, 0.965) : tone(0, 0.3, 0.05),
      light: light,
    );
  }

  final List<Color> tones;
  final Color field;

  final bool light;

  Color get main => tones[2];

  @override
  bool operator ==(Object other) =>
      other is CallPalette && other.field == field && other.light == light && _same(other.tones, tones);

  static bool _same(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(field, light, Object.hashAll(tones));
}

@immutable
class CallInk extends InheritedWidget {
  const CallInk({super.key, required this.dark, required super.child});

  final bool dark;

  Color get fg => dark ? Colors.white : const Color(0xFF14161F);
  Color get dim => fg.withValues(alpha: dark ? 0.72 : 0.66);
  Color get faint => fg.withValues(alpha: dark ? 0.5 : 0.46);
  Color get glass => dark ? Colors.white.withValues(alpha: 0.1) : Colors.white.withValues(alpha: 0.6);
  Color get glassBorder => dark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.06);

  Color get on => dark ? Colors.white.withValues(alpha: 0.94) : const Color(0xFF14161F).withValues(alpha: 0.88);
  Color get onGlyph => dark ? const Color(0xFF0B1020) : Colors.white;
  Color get warn => dark ? const Color(0xFFFF9AA8) : const Color(0xFFC6283E);

  static CallInk of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CallInk>() ?? const CallInk(dark: true, child: SizedBox());

  @override
  bool updateShouldNotify(CallInk old) => old.dark != dark;
}

class CallScene extends ChangeNotifier {
  double time = 0;

  double flow = 0;

  double level = 0;

  double energy = 0;

  double accent = 0;

  double breath = 0;
  double depth = 1;
  double _breathAt = 0;

  double think = 0;
  double hearing = 0;
  double speaking = 0;
  double muted = 0;

  double appear = 0;

  bool still = false;

  void tick(
    double seconds, {
    required CallPhase phase,
    required double mic,
    required double voice,
    required bool isMuted,
    bool still = false,
  }) {
    final dt = (seconds - time).clamp(0.0, 0.1);
    time = seconds;
    this.still = still;
    final target = switch (phase) {
      CallPhase.hearing => mic,
      CallPhase.speaking => voice,
      _ => 0.0,
    }.clamp(0.0, 1.0);
    double ease(double from, double to, double rate) => from + (to - from) * (1 - math.exp(-rate * dt));
    level = ease(level, target, target > level ? 22 : 8);
    energy = ease(energy, target, 1.4);
    accent = ease(accent, ((level - energy - 0.1) * 2.4).clamp(0.0, 1.0), 16);
    think = ease(think, phase == CallPhase.thinking || phase == CallPhase.starting ? 1 : 0, 2.5);
    hearing = ease(hearing, phase == CallPhase.hearing ? 1 : 0, 3);
    speaking = ease(speaking, phase == CallPhase.speaking ? 1 : 0, 3);
    muted = ease(muted, isMuted && phase != CallPhase.speaking ? 1 : 0, 4);
    appear = ease(appear, phase == CallPhase.ended ? 0 : 1, phase == CallPhase.ended ? 5 : 2.4);
    if (!still) {
      final period = (5.4 - think * 3.0 - hearing * 1.0 - speaking * 1.4).clamp(2.2, 6.0);
      final drift = 1 + 0.09 * math.sin(time * 0.21) + 0.05 * math.sin(time * 0.57 + 1.3);
      _breathAt = (_breathAt + dt / (period * drift)) % 1;
      flow += dt * (0.26 + think * 0.7 + energy * 0.7 + accent * 0.6 + (hearing + speaking) * 0.1) * (1 - muted * 0.7);
    }
    breath = _breathShape(_breathAt);
    depth = (1 - energy * 0.6) * (1 - think * 0.35) * (1 - muted * 0.5);
    notifyListeners();
  }

  double get scale {
    if (still) return 1 + level * 0.08;
    final breathing = (breath - 0.5) * 0.05 * depth;
    final voice = level * (0.04 + 0.04 * speaking) + accent * 0.04;
    return (0.86 + 0.14 * appear) * (1 + breathing + voice);
  }

  double get glow => breath * (0.07 + think * 0.05) * depth + level * 0.14 + accent * 0.14 + think * 0.04;

  double get spread =>
      0.48 + (breath - 0.5) * 0.05 * depth + think * 0.04 - hearing * 0.05 + speaking * (level * 0.06 + accent * 0.06);
}

double _breathShape(double at) {
  double s(double x) => 0.5 - 0.5 * math.cos(math.pi * x);
  if (at < 0.4) return s(at / 0.4);
  if (at < 0.88) return 1 - s((at - 0.4) / 0.48);
  return 0;
}

Color _drain(Color c, double amount) {
  if (amount <= 0) return c;
  final l = c.r * 0.3 + c.g * 0.59 + c.b * 0.11;
  return Color.lerp(c, Color.from(alpha: c.a, red: l, green: l, blue: math.min(1, l * 1.04)), amount * 0.9)!;
}

Offset _wander(double t, double a, double b, double phase) {
  final u = t * a + phase + 0.7 * math.sin(t * b + phase * 1.7);
  final v = t * b * 0.83 + phase * 2.1 + 0.6 * math.sin(t * a * 1.3 + phase);
  return Offset(math.sin(u), math.cos(v));
}

class CallField extends StatelessWidget {
  const CallField({super.key, required this.scene, required this.palette, this.center = 0.4});

  final CallScene scene;
  final CallPalette palette;

  final double center;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _FieldPainter(scene, palette, center), child: const SizedBox.expand()),
  );
}

class _FieldPainter extends CustomPainter {
  _FieldPainter(this.scene, this.palette, this.center) : super(repaint: scene);

  final CallScene scene;
  final CallPalette palette;
  final double center;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.field);
    final at = Offset(size.width / 2, size.height * center);
    final radius = size.width * (0.9 + scene.energy * 0.1 + (scene.breath - 0.5) * 0.04 * scene.depth);
    final tint = _drain(palette.main, scene.muted);
    final strength = (palette.light ? 0.2 : 0.12) + scene.energy * 0.05 + scene.breath * 0.025 * scene.depth;
    canvas.drawCircle(
      at,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            tint.withValues(alpha: strength * scene.appear),
            tint.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: at, radius: radius)),
    );
  }

  @override
  bool shouldRepaint(_FieldPainter old) => old.center != center || old.palette != palette;
}

class CallLight extends StatelessWidget {
  const CallLight({super.key, required this.scene, required this.palette, this.size = 300});

  final CallScene scene;
  final CallPalette palette;
  final double size;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _GlassPainter(scene, palette)),
    ),
  );
}

class _GlassPainter extends CustomPainter {
  _GlassPainter(this.scene, this.palette) : super(repaint: scene);

  final CallScene scene;
  final CallPalette palette;

  static const _paths = [
    (0.9, 0.62, 0.0, 0.66),
    (0.71, 1.05, 1.3, 0.56),
    (1.13, 0.77, 2.6, 0.72),
    (0.83, 0.94, 3.9, 0.64),
    (1.27, 0.69, 5.1, 0.54),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide * 0.25 * scene.scale;
    if (r <= 0.5) return;
    final light = palette.light;
    final fade = scene.appear;
    final muted = scene.muted;
    final tones = [for (final t in palette.tones) _drain(t, muted)];
    final strength = ((light ? 0.58 : 0.5) + scene.glow * 0.6) * fade;
    final disc = Rect.fromCircle(center: center, radius: r);

    final halo = tones[2].withValues(alpha: ((light ? 0.28 : 0.18) + scene.glow * 0.45) * fade);
    final outer = r * 2.145;
    canvas.drawCircle(
      center,
      outer,
      Paint()
        ..shader = RadialGradient(
          colors: [
            halo,
            halo.withValues(alpha: halo.a * 0.85),
            halo.withValues(alpha: halo.a * 0.5),
            halo.withValues(alpha: halo.a * 0.12),
            halo.withValues(alpha: 0),
          ],
          stops: const [0, 0.266, 0.476, 0.727, 1],
        ).createShader(Rect.fromCircle(center: center, radius: outer)),
    );

    canvas.save();
    canvas.clipPath(Path()..addOval(disc));
    canvas.drawRect(disc, Paint()..color = Colors.white.withValues(alpha: (light ? 0.55 : 0.035) * fade));
    canvas.saveLayer(disc, Paint());
    for (final (i, (a, b, phase, reach)) in _paths.indexed) {
      final at = center + _wander(scene.flow, a, b, phase) * r * scene.spread;
      final radius =
          r *
          reach *
          (1 +
              scene.level * 0.18 +
              scene.accent * 0.1 +
              (scene.breath - 0.5) * 0.06 * scene.depth +
              0.05 * math.sin(scene.flow * 1.7 + i));
      final tone = tones[i];
      canvas.drawCircle(
        at,
        radius,
        Paint()
          ..blendMode = light ? BlendMode.srcOver : BlendMode.screen
          ..shader = RadialGradient(
            colors: [
              tone.withValues(alpha: strength),
              tone.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: at, radius: radius)),
      );
    }
    canvas.restore();
    canvas.drawRect(
      disc,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.transparent,
            Colors.transparent,
            Colors.white.withValues(alpha: (light ? 0.3 : 0.12) * fade),
          ],
          stops: const [0, 0.78, 1],
        ).createShader(disc),
    );
    canvas.drawRect(
      disc,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -1.05),
          radius: 0.6,
          colors: [
            Colors.white.withValues(alpha: (light ? 0.42 : 0.16) * fade),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(disc),
    );
    canvas.restore();

    canvas.drawCircle(
      center,
      r - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = SweepGradient(
          colors: [
            for (final t in [...tones, tones.first]) Color.lerp(t, Colors.white, light ? 0.2 : 0.45)!,
          ],
          transform: GradientRotation(scene.flow * 0.7),
        ).createShader(disc)
        ..color = Colors.white.withValues(alpha: (light ? 0.9 : 0.6) * fade),
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) => old.palette != palette;
}

class CallEdgeGlow extends StatelessWidget {
  const CallEdgeGlow({super.key, required this.scene, required this.palette, this.radius = 44});

  final CallScene scene;
  final CallPalette palette;

  final double radius;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(painter: _EdgePainter(scene, palette, radius), child: const SizedBox.expand()),
    ),
  );
}

class _EdgePainter extends CustomPainter {
  _EdgePainter(this.scene, this.palette, this.radius) : super(repaint: scene);

  final CallScene scene;
  final CallPalette palette;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final strength =
        (0.05 +
            scene.breath * 0.02 * scene.depth +
            (scene.hearing + scene.speaking).clamp(0.0, 1.0) * 0.08 +
            scene.energy * 0.16 +
            scene.accent * 0.18) *
        scene.appear *
        (1 - scene.muted * 0.85);
    if (strength < 0.01) return;
    final frame = RRect.fromRectAndRadius((Offset.zero & size).deflate(1), Radius.circular(radius));
    final shader = SweepGradient(
      colors: [...palette.tones, palette.tones.first],
      transform: GradientRotation(scene.flow * 0.5),
    ).createShader(Offset.zero & size);
    final width = 10 + scene.energy * 6 + scene.accent * 5;
    final alpha = strength.clamp(0.0, 1.0);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..shader = shader;
    double falloff(double d) => math.exp(-d * d / (2 * 16 * 16));
    final peak = alpha * math.min(1.0, width / 40);
    for (var k = 0; k < 8; k++) {
      canvas.drawRRect(
        frame,
        paint
          ..strokeWidth = width + 12.0 * k
          ..color = Colors.white.withValues(alpha: peak * (falloff(6.0 * k) - falloff(6.0 * k + 6))),
      );
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) => old.radius != radius || old.palette != palette;
}

class CallClock extends StatefulWidget {
  const CallClock({super.key, required this.onTick, required this.child});

  final void Function(double seconds) onTick;
  final Widget child;

  @override
  State<CallClock> createState() => _CallClockState();
}

class _CallClockState extends State<CallClock> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  double? _last;

  void _tick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1e6;
    if (_last != null && now - _last! < 1 / 62) return;
    _last = now;
    widget.onTick(now);
  }

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
