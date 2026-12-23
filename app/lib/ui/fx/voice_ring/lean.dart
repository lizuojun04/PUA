// Portions derived from Libraries.dev Voice ring (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.


import 'dart:math' as math;

import 'frame.dart';

class LeanAmounts {
  const LeanAmounts({
    required this.move,
    required this.pull,
    required this.deform,
    required this.squash,
    required this.lens,
    required this.stretch,
    required this.split,
    required this.blur,
    required this.bounce,
  });

  final double move;
  final double pull;
  final double deform;
  final double squash;
  final double lens;
  final double stretch;
  final double split;
  final double blur;
  final double bounce;
}

const LeanAmounts ringLean = LeanAmounts(
  move: 0.21,
  pull: 0.36,
  deform: 0.28,
  squash: 0,
  lens: 0.49,
  stretch: 1.04,
  split: 1.01,
  blur: 1.24,
  bounce: 0.92,
);

const LeanAmounts monoLean = LeanAmounts(
  move: 0.55,
  pull: 0.36,
  deform: 0.28,
  squash: 0,
  lens: 0,
  stretch: 0,
  split: 0,
  blur: 1.24,
  bounce: 0.92,
);

const double leanMargin = 32;

double leanReach(LeanAmounts k, double size) {
  final share = k.move.abs() + k.pull.abs() + 2 * k.deform.abs();
  return share == 0 ? 0 : (size * 0.36 * share).ceilToDouble() + 2;
}

class EdgeBounce {
  double _x = 0;
  double _v = 0;
  bool _landed = false;

  double step(double press, double dt) {
    const w = 15.0;
    const z = 0.3;
    final n = math.max(1, (dt * 240).ceil());
    final h = dt / n;
    for (var i = 0; i < n; i++) {
      _v += (w * w * (press - _x) - 2 * z * w * _v) * h;
      _x += _v * h;
    }
    final ahead = _x - press;
    if (press <= 0) {
      _landed = false;
    } else if (ahead >= 0) {
      _landed = true;
    }
    return ahead < 0 && !_landed ? 0 : ahead;
  }
}

void leanFrame(
  OrbFrame frame,
  double pan,
  double size,
  LeanAmounts k, {
  double roomLeft = double.infinity,
  double roomRight = double.infinity,
  double bounce = 0,
}) {
  if (pan.abs() < 0.002 || (k.move == 0 && k.pull == 0 && k.deform == 0)) return;
  final c = size / 2;
  final r = size * 0.36;
  final side = pan < 0 ? -1.0 : 1.0;
  final amount = pan.abs();
  double shift(double x, double y) {
    final nx = (x - c) / r;
    final ny = (y - c) / r;
    final near = clamp01((nx * side + 1) / 2);
    final flank = math.max(0.0, nx * side);
    return pan * r * (k.move + k.pull * near * near + k.deform * flank * flank * math.exp(-ny * ny * 1.5));
  }

  final lens = k.lens.clamp(0.0, 2.0);
  final zone = r * 0.9;
  final bound = side > 0 ? roomRight : roomLeft;
  final finite = bound.isFinite;
  final gap = finite ? math.min(zone * 0.45, r * 0.3 * lens * math.max(0, k.stretch)) : 0.0;

  var scale = 1.0;
  var edge = double.infinity;
  const biggest = 1.0;
  if (finite) {
    edge = side > 0 ? size + bound : -bound;
    for (final s in frame.strokes) {
      final pts = s.pts;
      for (var i = 0; i < pts.length; i += 2) {
        final dx = shift(pts[i], pts[i + 1]) * side;
        if (dx > 1e-9) scale = math.min(scale, math.max(0, ((edge - pts[i]) * side - biggest - gap) / dx));
      }
    }
  }

  final pressure = scale < 1 ? math.min(1.0, (1 - scale) / 0.35) : 0.0;
  final hit = pressure > 0 ? bounce * k.bounce : 0.0;
  final pressed = math.min(1.4, pressure + math.max(0, hit));
  final recoil = r * 0.12 * math.max(0, -hit);
  final wall = edge - side * biggest;
  final rest = wall - side * gap;
  final band = r * 0.55 * pressed * k.squash;

  (double, double) bend(double x, double y) {
    final near = clamp01((((x - c) / r) * side + 1) / 2);
    final squeeze = 1 - 0.15 * k.deform * amount * scale * near;
    var bx = x + shift(x, y) * scale + side * (band * 0.5 - recoil);
    var by = c + (y - c) * squeeze;
    if (band > 0) {
      final into = (bx - (rest - side * band)) * side;
      if (into > 0) {
        final q = into / band;
        final flat = band * (q / math.sqrt(1 + q * q));
        bx = rest - side * band + side * flat;
        by = c + (by - c) * (1 + 0.18 * pressed * k.squash * (flat / band));
      }
    }
    return (bx, by);
  }

  for (final s in frame.strokes) {
    final pts = s.pts;
    for (var i = 0; i < pts.length; i += 2) {
      final (x, y) = bend(pts[i], pts[i + 1]);
      pts[i] = x;
      pts[i + 1] = y;
    }
  }
  if (pressure > 0) {
    final kk = lens * pressed;
    frame.contact = OrbContact(
      side: side,
      x: wall,
      press: pressure,
      lens: kk > 0.02
          ? OrbLens(
              zone: zone,
              gap: gap * math.min(1, pressed),
              flare: 0.22 * kk * math.max(0, k.stretch),
              split: zone * 0.1 * kk * math.max(0, k.split),
              blur: zone * 0.075 * kk * math.max(0, k.blur),
              cy: c,
            )
          : null,
    );
  }
  final light = frame.light;
  if (light != null) {
    final (cx, cy) = bend(light.cx, light.cy);
    final (sx, sy) = bend(light.spec.x, light.spec.y);
    light
      ..cx = cx
      ..cy = cy;
    light.spec
      ..x = sx
      ..y = sy;
  }
}
