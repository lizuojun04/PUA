// Portions derived from Libraries.dev Distortion waves (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'distortion_wave_style.dart';

Rect waveDefaultSource(DistortionWaveType type, Size size) => switch (type) {
  DistortionWaveType.vertical => Rect.fromLTWH(20, size.height - 92, size.width - 40, 58),
  DistortionWaveType.horizontal => Rect.fromLTWH(0, size.height * 0.343, 24, size.height * 0.3135),
  DistortionWaveType.center => Rect.fromCenter(center: size.center(Offset.zero), width: 64, height: 64),
};

class WaveFront {
  WaveFront._({
    required this.origin,
    required this.tilt,
    required this.spine,
    required this.radius,
    required this.moved,
    required this.squash,
    required this.time,
    required this.energy,
    required this.swell,
    required this.size,
    required this.gravity,
    required this.glow,
    required this.clearRadius,
    required this.hairClearRadius,
    required this.rim,
    required this.fallen,
    required this.sparkle,
    required this.flying,
    required this.launched,
    required this.hasCleared,
    required this.ring,
    required this.sideways,
    required this.hold,
  });

  factory WaveFront({
    required double progress,
    required Rect source,
    required Size size,
    required DistortionWaveStyle style,
    Offset? focus,
  }) {
    final duration = style.duration;
    final t = progress.clamp(0.0, 1.0) * duration;
    final sinceLaunch = t - style.anticipation;
    final gathered = smooth(0, math.max(style.anticipation, 0.001), t);
    final x = (sinceLaunch / style.travel).clamp(0.0, 1.0);
    final moved = style.easing(x);

    final ring = style.type == DistortionWaveType.center;
    final sideways = style.type == DistortionWaveType.horizontal;
    final fullSquash = ring ? 1.0 : _arcSquash;
    final startRadius = math.min(source.width, source.height) / 2;
    final length = sideways ? source.height : source.width;
    final startSpine = ring ? 0.0 : math.max(0.0, length / 2 - startRadius);
    final turned = sideways ? math.pi / 2 : 0.0;
    final axisX = math.cos(turned);
    final axisY = math.sin(turned);
    final centre = source.center;

    var lean = 0.0;
    if (!ring && focus != null) {
      final off = sideways ? focus.dy - centre.dy : focus.dx - centre.dx;
      lean = (off / math.max(length / 2, 1)).clamp(-1.0, 1.0);
    }
    final fullShift = lean * length / 2 * style.orientation;
    final fullLean = lean * style.orientation * _maxTilt;
    final fullTilt = turned + fullLean;
    final opening = smooth(0, 0.45, moved);

    final cs = math.cos(fullTilt);
    final sn = math.sin(fullTilt);
    var reach = 0.0;
    for (final corner in [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ]) {
      final dx = corner.dx - centre.dx - fullShift * axisX;
      final dy = corner.dy - centre.dy - fullShift * axisY;
      reach = math.max(reach, _hypot((cs * dx + sn * dy) * fullSquash, -sn * dx + cs * dy));
    }
    final crossed = reach + (style.swell + coverZone) * fullSquash;
    final settling = 1 - smooth(_settleStart, _settleEnd, x);

    final launchRadius = startRadius + math.max(style.launchGap, 0);
    final radius = sinceLaunch < 0
        ? launchRadius + style.inhale * (1 - gathered)
        : launchRadius + (crossed + _overshoot - launchRadius) * moved;
    final gatheredGlow = math.min(_gatheredGlowCap * math.max(style.gatherGlow, 0), 1.0);
    final clearStart = startRadius - style.rimSoftness;
    final clearEnd = reach + (style.rimSoftness + style.swell) * fullSquash;
    final falling = math.min(t / math.max(style.anticipation, 0.001), 1.0);

    return WaveFront._(
      origin: Offset(centre.dx + fullShift * opening * axisX, centre.dy + fullShift * opening * axisY),
      tilt: turned + fullLean * opening,
      spine: startSpine * (1 - opening),
      radius: radius,
      moved: moved,
      squash: 1 + (fullSquash - 1) * smooth(0, 0.5, moved),
      time: t,
      energy: smooth(0, 0.05, x) * settling,
      swell: style.swell * smooth(0, 0.3, moved),
      size: size,
      gravity: style.pull * gathered * (1 - smooth(0, _release, sinceLaunch)),
      glow: sinceLaunch < 0
          ? gatheredGlow * gathered
          : (gatheredGlow + (1 - gatheredGlow) * smooth(0, 0.07, x)) * settling,
      clearRadius:
          clearStart +
          (clearEnd - clearStart) * style.rimEasing((sinceLaunch - style.linger) / math.max(style.rimFade, 0.01)),
      hairClearRadius:
          clearStart +
          (clearEnd - clearStart) *
              style.rimEasing((sinceLaunch - style.linger - style.hairlineLinger) / math.max(style.hairlineFade, 0.01)),
      rim: style.rimStrength * smooth(0, 0.1, x) * (1 - smooth(0.9, 1, t / duration)),
      fallen: falling * falling,
      sparkle: smooth(0, math.max(style.anticipation, 0.001) * 0.35, t),
      flying: math.max(sinceLaunch, 0),
      launched: sinceLaunch > 0,
      hasCleared: radius > crossed,
      ring: ring,
      sideways: sideways,
      hold: ring ? startRadius : 0,
    );
  }

  final Offset origin;

  final double tilt;

  final double spine;

  final double radius;

  final double moved;

  final double squash;

  final double time;

  final double energy;

  final double swell;
  final Size size;

  final double gravity;

  final double glow;

  final double clearRadius;

  final double hairClearRadius;

  final double rim;

  final double fallen;

  final double sparkle;

  final double flying;

  final bool launched;

  final bool hasCleared;

  final bool ring;

  final bool sideways;

  final double hold;

  static const coverZone = 60.0;

  static const _arcSquash = 1.4;

  static const _release = 0.22;

  static const _gatheredGlowCap = 0.5;

  static const _overshoot = 100.0;

  static const _maxTilt = 0.45;

  static const _settleStart = 0.2;
  static const _settleEnd = 0.55;

  static double smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static double _hypot(double x, double y) => math.sqrt(x * x + y * y);
}

abstract final class WaveRim {
  static const count = 7;

  static void lumps(
    Float64List out, {
    required double time,
    required Size size,
    required double cornerRadius,
    double pulse = 0,
  }) {
    final ex = math.max(size.width / 2 - cornerRadius, 0.0);
    final ey = math.max(size.height / 2 - cornerRadius, 0.0);
    final perimeter = 4 * (ex + ey + 0.5 * math.pi * cornerRadius);
    const n = count;
    for (var i = 0; i < count; i++) {
      final fi = i.toDouble();
      final a = _hash(fi, 12.9898, 1.3);
      final b = _hash(fi, 78.233, 4.1);
      final c = _hash(fi, 39.425, 2.7);
      final breath = (0.25 + 0.3 * pulse) * math.sin(time * (1.1 + 1.2 * a) * (1 + pulse) + fi * 2.4);
      out[i * 3] = perimeter * (fi + 0.35 * a) / n + time * (-22 + 44 * b) * (1 + 2 * pulse);
      out[i * 3 + 1] = perimeter / n * (0.2 + 0.25 * c);
      out[i * 3 + 2] = (0.2 + 2.6 * b) * (1 + breath);
    }
  }

  static double _hash(double i, double a, double b) {
    final x = math.sin(i * a + b) * 43758.5453;
    return x - x.floorToDouble();
  }
}

class WaveParticle {
  factory WaveParticle(int index, DistortionWaveStyle style) {
    final i = (index + 1).toDouble();
    double scatter(double step) => (i * step) % 1;
    final small = scatter(0.5497004779);
    return WaveParticle._(
      index: i,
      column: (scatter(0.7548776662) * 2 - 1) * 0.92,
      heading: scatter(0.7548776662) * 2 * math.pi,
      pace: 0.35 + 0.72 * math.sqrt(scatter(0.8191725134)),
      drift: 15 + 50 * scatter(0.6710436067),
      sway: 3 + 11 * scatter(0.4142135624),
      swayRate: 2.5 + 3.5 * scatter(0.7320508076),
      twinkleRate: 8 + 12 * scatter(0.2360679775),
      phase: scatter(0.6180339887) * 2 * math.pi,
      life: style.particleLife * (0.4 + 0.6 * scatter(0.6457513111)),
      size: style.particleSize * (0.55 + 0.45 * small * small),
      brightness: 0.3 + 0.7 * scatter(0.6055512755),
      hop: 0.16 + 0.14 * scatter(0.1231056256),
      hopOffset: scatter(0.4721359550),
      reach: style.particleReach,
      flight: style.particleFlight,
      gap: style.particleGap,
      anticipation: style.anticipation,
      gatherDots: style.gatherDots,
      spread: style.particleSpread.clamp(0.0, 1.0),
    );
  }

  WaveParticle._({
    required this.index,
    required this.column,
    required this.heading,
    required this.pace,
    required this.drift,
    required this.sway,
    required this.swayRate,
    required this.twinkleRate,
    required this.phase,
    required this.life,
    required this.size,
    required this.brightness,
    required this.hop,
    required this.hopOffset,
    required this._reach,
    required this._flight,
    required this._gap,
    required this._anticipation,
    required this._gatherDots,
    required this._spread,
  });

  final double index;

  final double column;

  final double heading;

  final double pace;

  final double drift;

  final double sway;
  final double swayRate;
  final double twinkleRate;
  final double phase;

  final double life;

  final double size;

  final double brightness;

  final double hop;
  final double hopOffset;

  final double _reach;
  final double _flight;
  final double _gap;
  final double _anticipation;
  final double _gatherDots;
  final double _spread;

  static const _fan = 0.22;

  static const _bow = 0.3;

  Offset point(WaveFront front, Rect source) {
    if (front.ring) return front.launched ? _ringOutflow(front, source) : _ringInflow(front, source);
    return front.launched ? _outflow(front, source) : _inflow(front, source);
  }

  double opacity(WaveFront front) {
    final twinkle = 0.5 + 0.5 * math.sin(front.time * twinkleRate + phase);
    final glint = brightness * (0.7 + 0.3 * twinkle);
    if (!front.launched) {
      final along = hopAt(front.time).along;
      final hopping = WaveFront.smooth(0, 0.25, along) * (1 - WaveFront.smooth(0.55, 1, along));
      final ending = 1 - WaveFront.smooth(_anticipation * 0.75, _anticipation, front.time);
      return front.sparkle * hopping * ending * glint * _gatherDots;
    }
    final burning = 1 - WaveFront.smooth(life * 0.55, life, front.flying);
    return burning * glint;
  }

  ({double count, double along}) hopAt(double time) {
    final hops = time / hop + hopOffset;
    final count = hops.floorToDouble();
    return (count: count, along: hops - count);
  }

  static Offset _onSource(Rect source, bool sideways, double along, double out) => sideways
      ? Offset(source.center.dx + out, source.center.dy + along)
      : Offset(source.center.dx + along, source.center.dy - out);

  Offset _inflow(WaveFront front, Rect source) {
    final (:count, :along) = hopAt(front.time);
    final half = (front.sideways ? source.height : source.width) / 2;
    final face = (front.sideways ? source.width : source.height) / 2;
    final x = (_hash(index, count, 1) * 2 - 1) * (half + 24);
    final nearest = _gap + _flight;
    final away = nearest + math.max(_reach - nearest, 0) * _hash(index, count, 2);
    final start = _onSource(source, front.sideways, x, face + away);
    final corner = math.min(source.width, source.height) / 2;
    final target = _onSource(source, front.sideways, x.clamp(-half + corner, half - corner), face);
    final dx = target.dx - start.dx;
    final dy = target.dy - start.dy;
    final length = math.max(math.sqrt(dx * dx + dy * dy), 1);
    final travelled = _flight * along * along;
    return Offset(start.dx + dx / length * travelled, start.dy + dy / length * travelled);
  }

  Offset _outflow(WaveFront front, Rect source) {
    final start = math.min(source.width, source.height) / 2;
    final widening = 1 + _fan * front.moved * pace * _spread;
    final swaying = sway * math.sin(swayRate * front.flying + phase) * math.min(front.flying / 0.25, 1);
    final x = column * (front.sideways ? source.height : source.width) / 2 * widening + swaying;
    final height =
        (start + (front.radius - start) * pace * _spread) * (1 - _bow * column * column) +
        drift * front.flying * _spread;
    final cs = math.cos(front.tilt);
    final sn = math.sin(front.tilt);
    return Offset(front.origin.dx + cs * x + sn * height, front.origin.dy + sn * x - cs * height);
  }

  Offset _ringInflow(WaveFront front, Rect source) {
    final (:count, :along) = hopAt(front.time);
    final angle = _hash(index, count, 1) * 2 * math.pi;
    final nearest = math.min(source.width, source.height) / 2 + _gap + _flight;
    final away = nearest + math.max(_reach - nearest, 0) * _hash(index, count, 2);
    final distance = away - _flight * along * along;
    return Offset(source.center.dx + math.cos(angle) * distance, source.center.dy + math.sin(angle) * distance);
  }

  Offset _ringOutflow(WaveFront front, Rect source) {
    final edge = math.min(source.width, source.height) / 2;
    final distance = edge + ((front.radius - edge) * pace + drift * front.flying) * _spread;
    final swaying = sway * math.sin(swayRate * front.flying + phase) * math.min(front.flying / 0.25, 1);
    final dx = math.cos(heading);
    final dy = math.sin(heading);
    return Offset(front.origin.dx + dx * distance - dy * swaying, front.origin.dy + dy * distance + dx * swaying);
  }

  static double _hash(double i, double n, double salt) {
    final x = math.sin(i * 12.9898 + n * 78.233 + salt * 37.719) * 43758.5453;
    return x - x.floorToDouble();
  }
}
