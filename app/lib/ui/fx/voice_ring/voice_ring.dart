// Portions derived from Libraries.dev Voice ring (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.


import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/motion.dart';
import 'aura.dart';
import 'frame.dart';
import 'lean.dart';
import 'light.dart';
import 'refract.dart';
import 'tube.dart';
import 'voice.dart';

export 'aura.dart' show auraSpectrum;
export 'frame.dart' show SpectrumStop;
export 'voice.dart' show VoiceRingEmotion, VoiceRingLevel;

enum VoiceRingType { ring, mono }

enum VoiceRingState { idle, listening, speaking, processing }

enum VoiceRingTheme { auto, dark, light }

@immutable
class VoiceRingPalette {
  const VoiceRingPalette({required this.spectrum, this.tint});

  static const VoiceRingPalette original = VoiceRingPalette(spectrum: auraSpectrum);

  factory VoiceRingPalette.of(ColorScheme scheme) {
    final p = scheme.primary;
    final r = p.r * 255;
    final g = p.g * 255;
    final b = p.b * 255;
    final hue = toHsl(r, g, b).$1;
    final (_, la, lb) = toLab(r, g, b);
    final colourful = smoothstep(0.012, 0.045, math.sqrt(la * la + lb * lb));
    final themed = [for (final s in auraSpectrum) recolourStop(s, hue, spectrumSwing, 1)];
    return VoiceRingPalette(spectrum: gradeSpectrum(themed, chroma: 0.65 * (0.18 + 0.82 * colourful)));
  }

  final List<SpectrumStop> spectrum;

  final Color? tint;

  @override
  bool operator ==(Object other) =>
      other is VoiceRingPalette && other.tint == tint && listEquals(other.spectrum, spectrum);

  @override
  int get hashCode => Object.hash(tint, Object.hashAll(spectrum));
}

class VoiceRing extends StatefulWidget {
  const VoiceRing({
    super.key,
    this.type = VoiceRingType.ring,
    this.state = VoiceRingState.listening,
    this.size = 160,
    this.level,
    this.sensitivity = 0.85,
    this.speed = 1,
    this.theme = VoiceRingTheme.auto,
    this.emotion,
    this.direction,
    this.palette,
    this.paused = false,
    this.semanticLabel,
  });

  final VoiceRingType type;

  final VoiceRingState state;

  final double size;

  final double Function()? level;

  final double sensitivity;

  final double speed;

  final VoiceRingTheme theme;

  final VoiceRingEmotion? emotion;

  final double? direction;

  final VoiceRingPalette? palette;

  final bool paused;

  final String? semanticLabel;

  @override
  State<VoiceRing> createState() => _VoiceRingState();
}

class _VoiceRingState extends State<VoiceRing> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _RingEngine _engine = _RingEngine();
  bool _reduced = false;
  bool _dark = true;
  double _dpr = 1;
  double _screenWidth = double.infinity;
  ColorScheme? _paletteScheme;
  VoiceRingPalette? _themePalette;
  Object? _stillKey;
  double? _lastStep;
  double? _lastPaint;
  double _lastMeasure = double.negativeInfinity;

  bool get _loops => !widget.paused && (!_reduced || widget.level != null || widget.state == VoiceRingState.processing);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configure();
  }

  @override
  void didUpdateWidget(VoiceRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
  }

  void _configure() {
    _reduced = AppMotion.reduced(context);
    _dark = switch (widget.theme) {
      VoiceRingTheme.auto => Theme.of(context).brightness == Brightness.dark,
      VoiceRingTheme.dark => true,
      VoiceRingTheme.light => false,
    };
    _dpr = MediaQuery.devicePixelRatioOf(context);
    _screenWidth = MediaQuery.sizeOf(context).width;
    var palette = widget.palette;
    if (palette == null) {
      final scheme = Theme.of(context).colorScheme;
      if (scheme != _paletteScheme) {
        _paletteScheme = scheme;
        _themePalette = VoiceRingPalette.of(scheme);
      }
      palette = _themePalette!;
    }
    final w = widget;
    _engine.configure(w.type, w.size, palette, hasDirection: w.direction != null);
    if (w.type == VoiceRingType.ring && w.direction != null) EdgeLens.load();

    if (_loops) {
      if (!_ticker.isActive) {
        _lastStep = null;
        _lastPaint = null;
        _ticker.start();
      }
      if (_engine.frame == null) _step(1 / 60);
      _stillKey = null;
    } else {
      if (_ticker.isActive) _ticker.stop();
      final key = Object.hash(w.type, w.size, w.state, w.emotion, w.direction, w.speed, palette, _dark, _reduced);
      if (key != _stillKey || _engine.frame == null) {
        _stillKey = key;
        _step(1 / 60);
      }
    }
  }

  void _tick(Duration elapsed) {
    final now = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    if (_lastPaint != null && now - _lastPaint! < 1 / 62) return;
    _lastPaint = now;
    final dt = _lastStep == null ? 1 / 60 : math.min(0.05, now - _lastStep!);
    _lastStep = now;
    if (widget.direction != null && now - _lastMeasure >= 0.5) {
      _lastMeasure = now;
      _measure();
    }
    _step(dt);
  }

  void _measure() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final x = box.localToGlobal(Offset.zero).dx;
    _engine.setRoom(
      math.max(0, (x - leanMargin).floorToDouble()),
      math.max(0, (_screenWidth - x - widget.size - leanMargin).floorToDouble()),
    );
  }

  void _step(double dt) {
    final w = widget;
    _engine.step(
      dt,
      state: w.state,
      level: w.level,
      sensitivity: w.sensitivity,
      speed: w.speed,
      emotion: w.emotion,
      direction: w.direction,
      reduced: _reduced,
      paused: w.paused,
    );
  }

  @override
  void dispose() {
    _ticker.dispose();
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ring = RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _RingPainter(_engine, dark: _dark, dpr: _dpr),
      ),
    );
    final label = widget.semanticLabel;
    return label == null ? ring : Semantics(image: true, label: label, child: ring);
  }
}

class _Preset {
  const _Preset({
    required this.speed,
    required this.driveGain,
    required this.voiceSpeed,
    required this.segs,
    required this.minSegs,
    required this.lean,
  });

  final double speed;

  final double driveGain;

  final double voiceSpeed;

  final int segs;
  final int minSegs;
  final LeanAmounts lean;

  int segsAt(double size) {
    final scale = (size / 200).clamp(0.2, 1.4);
    return math.max(minSegs, (segs * math.sqrt(scale)).round());
  }
}

const _ringPreset = _Preset(speed: 1.6, driveGain: 2, voiceSpeed: 0.9, segs: 140, minSegs: 24, lean: ringLean);
const _monoPreset = _Preset(speed: 1.2, driveGain: 4, voiceSpeed: 1, segs: 180, minSegs: 48, lean: monoLean);

const double _threshold = 0.04;
const double _attack = 0.06;
const double _release = 0.32;
const double _idle = 0.1;
const double _calm = 0.4;

class _RingEngine extends ChangeNotifier {
  final VoiceFollower _follower = VoiceFollower();
  final GlowFollower _glow = GlowFollower();
  final EdgeBounce _bounce = EdgeBounce();
  final LightPainter _light = LightPainter();
  final TubePainter _tube = TubePainter();
  final EdgeLens _lens = EdgeLens();
  final Paint _isolate = Paint();
  double _press = 0;

  VoiceRingType _type = VoiceRingType.ring;
  _Preset _preset = _ringPreset;
  double _size = 160;
  AuraFrameBuilder? _aura;
  MonoFrameBuilder? _mono;
  Rgb? _tint;
  Color? _tintColor;
  bool _hasDirection = false;
  double _roomLeft = double.infinity;
  double _roomRight = double.infinity;

  OrbFrame? frame;

  void configure(VoiceRingType type, double size, VoiceRingPalette palette, {required bool hasDirection}) {
    _type = type;
    _size = size;
    _hasDirection = hasDirection;
    _preset = type == VoiceRingType.ring ? _ringPreset : _monoPreset;
    final segs = _preset.segsAt(size);
    if (type == VoiceRingType.ring) {
      if (_aura?.segs != segs) _aura = AuraFrameBuilder(segs: segs);
      _aura!.stops = palette.spectrum;
    } else if (_mono?.segs != segs) {
      _mono = MonoFrameBuilder(segs: segs);
    }
    if (palette.tint != _tintColor) {
      final t = _tintColor = palette.tint;
      _tint = t == null ? null : Rgb(t.r * 255, t.g * 255, t.b * 255);
    }
  }

  void setRoom(double left, double right) {
    if ((left - _roomLeft).abs() > 1 || (right - _roomRight).abs() > 1) {
      _roomLeft = left;
      _roomRight = right;
    }
  }

  double get _reach => _hasDirection ? leanReach(_preset.lean, _size) : 0;
  double get _left => math.min(_reach, _roomLeft);
  double get _right => math.min(_reach, _roomRight);

  void step(
    double dt, {
    required VoiceRingState state,
    required double Function()? level,
    required double sensitivity,
    required double speed,
    required VoiceRingEmotion? emotion,
    required double? direction,
    required bool reduced,
    required bool paused,
  }) {
    final f = _follower;
    final hears = state == VoiceRingState.listening || state == VoiceRingState.speaking;
    if (hears && level != null) {
      f.readLevel(level(), sensitivity);
    } else {
      f.readSilence();
    }
    final voice = f.step(
      dt,
      threshold: _threshold,
      attack: _attack,
      release: _release,
      idle: _idle,
      driveGain: _preset.driveGain * _preset.voiceSpeed,
      calm: _calm,
      rate: _preset.speed * speed,
      processing: state == VoiceRingState.processing,
      direction: direction ?? 0,
      still: reduced,
    );
    _glow.step(dt, emotion == null ? null : emotionColors[emotion], f.clock, still: paused || reduced);
    final built = _type == VoiceRingType.ring ? _aura!.build(_size, f.t, voice) : _mono!.build(_size, f.t, voice);
    final hit = paused || reduced ? 0.0 : _bounce.step(_press, dt);
    leanFrame(built, voice.pan, _size, _preset.lean, roomLeft: _left, roomRight: _right, bounce: hit);
    _press = built.contact?.press ?? 0;
    frame = built;
    notifyListeners();
  }

  void paint(Canvas canvas, {required bool dark, required double dpr}) {
    final f = frame;
    if (f == null) return;
    final pad = _reach > 0 ? leanMargin : 0.0;
    final box = Rect.fromLTRB(-(_left + pad), 0, _size + _right + pad, _size);
    void marks(Canvas c) {
      c
        ..save()
        ..clipRect(box)
        ..saveLayer(box, _isolate);
      if (f.light != null) {
        _light.paint(c, f, dark: dark, bounds: box, tint: _tint, glow: _glow);
      } else {
        _tube.paint(c, f, dark: dark, tint: _tint, glow: _glow);
      }
      c
        ..restore()
        ..restore();
    }

    final contact = f.contact;
    final lens = contact?.lens;
    final program = EdgeLens.program;
    if (contact != null && lens != null && program != null) {
      _lens.paint(canvas, box, dpr, contact, lens, program, marks);
    } else {
      marks(canvas);
    }
  }

  @override
  void dispose() {
    _lens.dispose();
    super.dispose();
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.engine, {required this.dark, required this.dpr}) : super(repaint: engine);

  final _RingEngine engine;
  final bool dark;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) => engine.paint(canvas, dark: dark, dpr: dpr);

  @override
  bool shouldRepaint(_RingPainter old) => old.engine != engine || old.dark != dark || old.dpr != dpr;
}
