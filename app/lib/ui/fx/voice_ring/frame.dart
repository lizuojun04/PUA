// Portions derived from Libraries.dev Voice ring (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.


import 'dart:math' as math;
import 'dart:typed_data';

const double tau = math.pi * 2;

double clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

double smoothstep(double e0, double e1, double x) {
  final t = clamp01((x - e0) / (e1 - e0));
  return t * t * (3 - 2 * t);
}

double hashD(double a, double b) {
  final h = math.sin(a * 12.9898 + b * 78.233) * 43758.5453;
  return h - h.floorToDouble();
}

double radiusScale(double size, [double pow = 0.6]) => math.pow(size / 200, pow).toDouble();

class RingStroke {
  RingStroke(int n, {bool depth = false})
    : pts = Float64List(2 * n),
      a = Float64List(n),
      z = depth ? Float64List(n) : null;

  final Float64List pts;

  final Float64List a;

  final Float64List? z;

  double w = 1;

  int get length => a.length;
}

class LightSpec {
  double x = 0;
  double y = 0;
  double r = 0;
  double a = 0;
}

typedef SpectrumStop = (double, double, double, double);

class FrameLight {
  double cx = 0;
  double cy = 0;
  double r = 0;

  List<SpectrumStop> stops = const [];

  double angle = 0;

  double intensity = 0;

  double halo = 0;

  final LightSpec spec = LightSpec();

  double fringe = 0;
}

class FrameTube {
  const FrameTube({
    required this.shine,
    required this.contrast,
    required this.depth,
    required this.saturation,
    required this.gradient,
    required this.gradientAngle,
    required this.gradientSpin,
    required this.colorBrightness,
    required this.positiveBrightness,
    required this.negativeBrightness,
    required this.calmBrightness,
  });

  final double shine;
  final double contrast;
  final double depth;
  final double saturation;
  final double gradient;
  final double gradientAngle;
  final double gradientSpin;
  final double colorBrightness;
  final double positiveBrightness;
  final double negativeBrightness;
  final double calmBrightness;
}

class OrbLens {
  const OrbLens({
    required this.zone,
    required this.gap,
    required this.flare,
    required this.split,
    required this.blur,
    required this.cy,
  });

  final double zone;
  final double gap;
  final double flare;
  final double split;
  final double blur;
  final double cy;
}

class OrbContact {
  const OrbContact({required this.side, required this.x, required this.press, this.lens});

  final double side;

  final double x;

  final double press;

  final OrbLens? lens;
}

class OrbFrame {
  OrbFrame(this.strokes, {this.light, this.tube});

  final List<RingStroke> strokes;

  final FrameLight? light;

  final FrameTube? tube;

  OrbContact? contact;
}

double _sinc(double a) => a < 1e-6 ? 1 : math.sin(a) / a;
final double _kLobe1 = math.sqrt(2.1 * 2.1 + 1.3 * 1.3);
final double _kLobe2 = math.sqrt(1.9 * 1.9 + 1.7 * 1.7);
final double _kFineDiff = math.sqrt(1.4 * 1.4 + 3.7 * 3.7 + 3.1 * 3.1);
final double _kFineSum = math.sqrt(7.2 * 7.2 + 3.7 * 3.7 + 3.1 * 3.1);

class SkinField {
  double _aLobe = 0;
  double _aFine = 0;
  double _k = 1;
  double _p1 = 0;
  double _p2 = 0;
  double _p3 = 0;
  double _p4 = 0;
  double _mean = 0;

  void set(double aLobe, double aFine, double t, [double radius = 1]) {
    _aLobe = aLobe;
    _aFine = aFine;
    final k = _k = 1 / math.max(0.05, radius);
    _p1 = 0.9 * t;
    _p2 = -0.7 * t + 1.3;
    _p3 = 2.1 * t;
    _p4 = -1.6 * t;
    _mean =
        aLobe * (0.55 * math.sin(_p1) * _sinc(_kLobe1 * k) + 0.45 * math.sin(_p2) * _sinc(_kLobe2 * k)) +
        aFine * 0.5 * (math.cos(_p3 - _p4) * _sinc(_kFineDiff * k) - math.cos(_p3 + _p4) * _sinc(_kFineSum * k));
  }

  double at(double x, double y, double z) {
    x *= _k;
    y *= _k;
    z *= _k;
    return _aLobe * (0.55 * math.sin(2.1 * x + 1.3 * y + _p1) + 0.45 * math.sin(1.7 * z - 1.9 * y + _p2)) +
        _aFine * math.sin(4.3 * x - 3.1 * z + _p3) * math.sin(3.7 * y + 2.9 * x + _p4) -
        _mean;
  }
}
