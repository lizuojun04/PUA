// Portions derived from Libraries.dev Voice ring (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.


import 'dart:math' as math;
import 'dart:typed_data';

const int spectrumN = 16;

const double _tau = math.pi * 2;

const double _spinRate = 2.1;
const double _settleMax = 0.3;
const double _panIn = 2.5;
const double _panOut = 1.6;
const double _softAttack = 0.35;
const double _softRelease = 0.9;

const double _baseGain = 5;

abstract final class VoiceRingLevel {
  static double mic(double shown) => fromDbfs(shown * 50 - 60);

  static double playback(double shown) => fromDbfs(shown * 40 - 50);

  static double fromDbfs(double db) => math.pow(10, db / 20) * _baseGain;
}

class VoiceInput {
  double level = 0;

  final Float64List bands = Float64List(3);

  double soft = 0;

  final Float64List softBands = Float64List(3);

  final Float64List spectrum = Float64List(spectrumN);

  double drive = 0;

  double processing = 0;

  double spin = 0;

  double pan = 0;
}

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

double shapeLevel(double raw, double threshold) {
  if (raw <= threshold) return 0;
  final t = (raw - threshold) / math.max(0.001, 1 - threshold);
  return _clamp01((1 - math.exp(-3 * t)) / (1 - math.exp(-3)));
}

double followLevel(double prev, double target, double dt, double attack, double release) {
  final tau = target > prev ? attack : release;
  return prev + (target - prev) * (1 - math.exp(-dt / math.max(0.001, tau)));
}

class VoiceFollower {
  double clock = 0;

  double t = 0;

  double _drive = 0;
  double _level = 0;
  final Float64List _bands = Float64List(3);
  double _heard = 0;
  double _proc = 0;
  double _spin = 0;
  double _pan = 0;
  double _panVel = 0;
  double _rawLevel = 0;
  final Float64List _rawBands = Float64List(3);
  final Float64List _rawSpectrum = Float64List(spectrumN);

  final VoiceInput out = VoiceInput();

  void readLevel(double level, double sensitivity) {
    final raw = _clamp01(level) * sensitivity;
    final t = clock;
    _rawLevel = raw;
    _rawBands[0] = raw;
    _rawBands[1] = raw * (0.72 + 0.28 * math.sin(t * 2.3));
    _rawBands[2] = raw * (0.6 + 0.4 * math.sin(t * 3.7 + 2));
    final c1 = 0.28 + 0.1 * math.sin(t * 2.3) + 0.05 * math.sin(t * 5.1);
    final c2 = 0.64 + 0.1 * math.sin(t * 1.7 + 1);
    for (var k = 0; k < spectrumN; k++) {
      final f = k / (spectrumN - 1);
      final hump = math.exp(-(f - c1) * (f - c1) / 0.012) + 0.6 * math.exp(-(f - c2) * (f - c2) / 0.008);
      _rawSpectrum[k] = raw * (0.25 + 0.75 * hump) * (1 - 0.4 * f);
    }
  }

  void readSilence() {
    _rawLevel = 0;
    _rawBands.fillRange(0, 3, 0);
    _rawSpectrum.fillRange(0, spectrumN, 0);
  }

  VoiceInput step(
    double dt, {
    required double threshold,
    required double attack,
    required double release,
    required double idle,
    required double driveGain,
    required double calm,
    required double rate,
    required bool processing,
    required double direction,
    required bool still,
  }) {
    final p = _proc = followLevel(_proc, processing ? 1 : 0, dt, 0.35, 0.5);
    final pace = calm + (1 - calm) * math.min(1, math.max(_heard * 2.5, p));
    if (!still) {
      clock += dt;
      t += dt * rate * pace * (1 + 0.5 * p);
    }
    final target = shapeLevel(_rawLevel, threshold);
    _level = followLevel(_level, target, dt, attack, release);
    _heard = followLevel(_heard, _level, dt, _softAttack, _softRelease);
    for (var b = 0; b < 3; b++) {
      _bands[b] = followLevel(_bands[b], shapeLevel(_rawBands[b], threshold * 0.6), dt, attack, release * 1.15);
    }
    final o = out;
    for (var k = 0; k < spectrumN; k++) {
      o.spectrum[k] = followLevel(o.spectrum[k], shapeLevel(_rawSpectrum[k], threshold * 0.6), dt, attack, release);
    }

    final breathe = still ? 0.5 : 0.5 + 0.5 * math.sin(_tau * clock / 6);
    final lift = idle * breathe * (1 - p);
    o.level = _level + (1 - _level) * lift;
    for (var b = 0; b < 3; b++) {
      o.bands[b] = _bands[b] + (1 - _bands[b]) * lift * 0.6;
    }
    o.soft = followLevel(o.soft, o.level, dt, _softAttack, _softRelease);
    for (var b = 0; b < 3; b++) {
      o.softBands[b] = followLevel(o.softBands[b], o.bands[b], dt, _softAttack, _softRelease);
    }
    if (!still) _drive += dt * rate * (pace + driveGain * _level + 1.3 * p);
    o.drive = _drive;
    o.processing = p;
    if (!still) {
      final home = (_spin / _tau - 1e-6).ceilToDouble() * _tau;
      final settle = math.min(_settleMax, (home - _spin) * 0.6);
      _spin += dt * (_spinRate * rate * p + settle * (1 - p));
    }
    o.spin = _spin;
    final raw = direction.clamp(-1.0, 1.0);
    final goal = _heard > 0.06 && !processing ? raw : 0.0;
    final w = goal.abs() > _pan.abs() ? _panIn : _panOut;
    _panVel += (w * w * (goal - _pan) - 2 * w * _panVel) * dt;
    _pan += _panVel * dt;
    o.pan = _pan;
    return o;
  }
}

enum VoiceRingEmotion { positive, negative, calm }

class Rgb {
  const Rgb(this.r, this.g, this.b);

  final double r;
  final double g;
  final double b;
}

const Map<VoiceRingEmotion, Rgb> emotionColors = {
  VoiceRingEmotion.positive: Rgb(92, 224, 150),
  VoiceRingEmotion.negative: Rgb(255, 104, 104),
  VoiceRingEmotion.calm: Rgb(104, 162, 255),
};

const double _glowIn = 0.7;
const double _glowOut = 1.1;
const double _glowShift = 0.6;

class GlowFollower {
  double r = 0;
  double g = 0;
  double b = 0;

  double amount = 0;

  double t = 0;

  void step(double dt, Rgb? target, double t, {required bool still}) {
    double ease(double tau) => still ? 1 : 1 - math.exp(-dt / tau);
    final goal = target == null ? 0.0 : 1.0;
    amount += (goal - amount) * ease(goal > amount ? _glowIn : _glowOut);
    if (target != null) {
      final k = amount < 0.03 ? 1.0 : ease(_glowShift);
      r += (target.r - r) * k;
      g += (target.g - g) * k;
      b += (target.b - b) * k;
    }
    this.t = t;
  }
}
