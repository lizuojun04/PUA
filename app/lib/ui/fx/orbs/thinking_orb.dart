// Portions derived from Libraries.dev Thinking orbs (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.


import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/motion.dart';
import 'orb_core.dart';
import 'orb_modes.dart';
import 'orb_presets.dart';

export 'orb_presets.dart' show OrbSize, OrbState;

const _stillT = 0.6;

enum OrbTheme {
  auto,

  dark,

  light,
}

@immutable
final class OrbInk {
  const OrbInk.theme() : color = null, _mono = false;

  const OrbInk.mono() : color = null, _mono = true;

  const OrbInk.tint(Color this.color) : _mono = false;

  final Color? color;
  final bool _mono;

  Color resolve(ColorScheme scheme, {required bool dark}) {
    if (color case final c?) return c;
    if (_mono) return dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
    final base = HSLColor.fromColor(scheme.primary);
    final sat = (base.saturation * 0.62).clamp(0.22, 0.42);
    return HSLColor.fromAHSL(1, base.hue, sat, dark ? 0.9 : 0.16).toColor();
  }

  @override
  bool operator ==(Object other) => other is OrbInk && other.color == color && other._mono == _mono;

  @override
  int get hashCode => Object.hash(color, _mono);
}

class ThinkingOrb extends StatefulWidget {
  const ThinkingOrb({
    super.key,
    this.state = OrbState.working,
    this.size = OrbSize.px64,
    this.theme = OrbTheme.auto,
    this.ink = const OrbInk.theme(),
    this.speed = 1,
    this.paused = false,
    this.displaySize,
    this.semanticLabel,
  });

  final OrbState state;

  final OrbSize size;

  final OrbTheme theme;

  final OrbInk ink;

  final double speed;

  final bool paused;

  final double? displaySize;

  final String? semanticLabel;

  @override
  State<ThinkingOrb> createState() => _ThinkingOrbState();
}

class _ThinkingOrbState extends State<ThinkingOrb> with SingleTickerProviderStateMixin {
  final _clock = _OrbClock();
  final _frame = OrbFrame();
  late final Ticker _ticker = createTicker((_) => _clock.tick());
  bool _reduced = false;
  double? _frozen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.reduced(context);
    _frozen = context.dependOnInheritedWidgetOfExactType<OrbFrozenTime>()?.t;
    _sync();
  }

  @override
  void didUpdateWidget(ThinkingOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    _clock.speed = resolvePreset(widget.state, widget.size).speed * widget.speed;
    final still = _frozen ?? (_reduced ? _stillT : null);
    final run = still == null && !widget.paused;
    _clock.running = run;
    if (still != null && still != _clock.t) {
      _clock
        ..t = still
        ..tick();
    }
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = switch (widget.theme) {
      OrbTheme.dark => true,
      OrbTheme.light => false,
      OrbTheme.auto => theme.brightness == Brightness.dark,
    };
    final box = widget.displaySize ?? widget.size.px;
    Widget orb = SizedBox.square(
      dimension: box,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _OrbPainter(
            clock: _clock,
            frame: _frame,
            preset: resolvePreset(widget.state, widget.size),
            size: widget.size.px,
            dark: dark,
            ink: widget.ink.resolve(theme.colorScheme, dark: dark),
          ),
        ),
      ),
    );
    final label = widget.semanticLabel;
    if (label != null) orb = Semantics(label: label, image: true, child: orb);
    return orb;
  }
}

class OrbFrozenTime extends InheritedWidget {
  const OrbFrozenTime({super.key, required this.t, required super.child});

  final double t;

  @override
  bool updateShouldNotify(OrbFrozenTime oldWidget) => t != oldWidget.t;
}

class _OrbClock extends ChangeNotifier {
  double speed = 1;
  bool running = false;

  double t = _stillT;

  double now() {
    if (running) {
      t = SchedulerBinding.instance.currentFrameTimeStamp.inMicroseconds / Duration.microsecondsPerSecond * speed;
    }
    return t;
  }

  void tick() => notifyListeners();
}

class _OrbPainter extends CustomPainter {
  _OrbPainter({
    required this.clock,
    required this.frame,
    required this.preset,
    required this.size,
    required this.dark,
    required this.ink,
  }) : _r = ink.r * 255,
       _g = ink.g * 255,
       _b = ink.b * 255,
       super(repaint: clock);

  final _OrbClock clock;
  final OrbFrame frame;
  final OrbPreset preset;

  final double size;
  final bool dark;
  final Color ink;
  final double _r, _g, _b;
  final _fill = Paint();
  final _stroke = Paint()..style = PaintingStyle.stroke;

  Color _inkOf(double white, double alpha) {
    final w = white.clamp(0.0, 1.0);
    final double r, g, b;
    if (dark) {
      r = (_r * (1 - w)).roundToDouble();
      g = (_g * (1 - w)).roundToDouble();
      b = (_b * (1 - w)).roundToDouble();
    } else {
      r = (_r + (255 - _r) * w).roundToDouble();
      g = (_g + (255 - _g) * w).roundToDouble();
      b = (_b + (255 - _b) * w).roundToDouble();
    }
    return Color.from(alpha: math.min(1.0, alpha), red: r / 255, green: g / 255, blue: b / 255);
  }

  @override
  void paint(Canvas canvas, Size box) {
    final f = frame;
    modeFrames[preset.mode]!(f, size, clock.now(), preset.opts);
    final zoom = box.width / size;
    if (zoom != 1) {
      canvas
        ..save()
        ..scale(zoom);
    }
    for (var k = 0; k < f.lineCount; k++) {
      _stroke
        ..color = _inkOf(f.lineWhite(k), f.lineA(k))
        ..strokeWidth = f.lineW(k);
      canvas.drawLine(Offset(f.lineX1(k), f.lineY1(k)), Offset(f.lineX2(k), f.lineY2(k)), _stroke);
    }
    for (var k = 0; k < f.dotCount; k++) {
      _fill.color = _inkOf(f.white(k), f.a(k));
      canvas.drawCircle(Offset(f.x(k), f.y(k)), f.r(k), _fill);
    }
    if (zoom != 1) canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbPainter old) =>
      old.preset != preset || old.size != size || old.dark != dark || old.ink != ink || old.clock != clock;
}
