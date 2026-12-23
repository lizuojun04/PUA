// Portions derived from Libraries.dev Voice (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/motion.dart';
import 'voice_driver.dart';
import 'voice_painter.dart';
import 'voice_style.dart';

export 'voice_driver.dart' show VoiceBeamMotion, VoiceLevelScale;
export 'voice_style.dart' show VoiceBandColors, VoiceBeamColorVariant, VoiceBeamType;

class VoiceBeam extends StatefulWidget {
  const VoiceBeam({
    super.key,
    required this.child,
    this.foreground,
    this.type = VoiceBeamType.standard,
    this.level,
    this.levelScale = VoiceLevelScale.linear,
    this.motion,
    this.active = true,
    this.paused = false,
    this.colorVariant,
    this.colors,
    this.bandColors,
    this.theme,
    this.borderRadius = 16,
    this.scale,
    this.sensitivity = 3.1,
    this.threshold = 0.015,
    this.attack = 0.325,
    this.release = 0.86,
    this.idle,
    this.breatheDuration = 5.2,
    this.bands = true,
    this.reach,
    this.spread,
    this.flow,
    this.bend,
    this.bandStrength,
    this.bandWidth,
    this.glowSize,
    this.strength,
    this.brightness,
    this.saturation,
    this.staticColors = false,
    this.hueRange,
    this.hueDuration,
  });

  final Widget child;

  final Widget? foreground;

  final VoiceBeamType type;

  final ValueListenable<double>? level;

  final VoiceLevelScale levelScale;

  final ValueListenable<VoiceBeamMotion>? motion;

  final bool active;

  final bool paused;

  final VoiceBeamColorVariant? colorVariant;

  final List<Color>? colors;

  final VoiceBandColors? bandColors;

  final Brightness? theme;

  final double borderRadius;

  final double? scale;

  final double sensitivity;

  final double threshold;

  final double attack;

  final double release;

  final double? idle;

  final double breatheDuration;

  final bool bands;

  final double? reach;

  final double? spread;

  final double? flow;

  final double? bend;

  final double? bandStrength;

  final double? bandWidth;

  final double? glowSize;

  final double? strength;

  final double? brightness;

  final double? saturation;

  final bool staticColors;

  final double? hueRange;

  final double? hueDuration;

  @override
  State<VoiceBeam> createState() => _VoiceBeamState();
}

class _VoiceBeamState extends State<VoiceBeam> with SingleTickerProviderStateMixin {
  final _engine = VoiceGlowEngine();
  final _renderer = VoiceGlowRenderer();
  final _repaint = _Repaint();
  late final Ticker _ticker = createTicker(_tick);
  late VoiceGlowConfig _config;
  Duration? _last;
  bool _reduced = false;
  ValueListenable<double>? _levelHeard;
  ValueListenable<VoiceBeamMotion>? _motionHeard;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.reduced(context);
    _config = _resolve();
    _sync();
  }

  @override
  void didUpdateWidget(VoiceBeam oldWidget) {
    super.didUpdateWidget(oldWidget);
    _config = _resolve();
    _sync();
  }

  VoiceGlowConfig _resolve() {
    final theme = Theme.of(context);
    final w = widget;
    return VoiceGlowConfig.resolve(
      type: w.type,
      dark: (w.theme ?? theme.brightness) == Brightness.dark,
      scheme: theme.colorScheme,
      colorVariant: w.colorVariant,
      colors: w.colors,
      bandColors: w.bandColors,
      radius: w.borderRadius,
      levelScale: w.levelScale,
      sensitivity: w.sensitivity,
      threshold: w.threshold,
      attack: w.attack,
      release: w.release,
      breatheDuration: w.breatheDuration,
      bands: w.bands,
      scale: w.scale,
      glowSize: w.glowSize,
      idle: w.idle,
      reach: w.reach,
      spread: w.spread,
      flow: w.flow,
      bend: w.bend,
      bandStrength: w.bandStrength,
      bandWidth: w.bandWidth,
      strength: w.strength,
      brightness: w.brightness,
      saturation: w.saturation,
      staticColors: w.staticColors,
      hueRange: w.hueRange,
      hueDuration: w.hueDuration,
      reducedMotion: _reduced,
    );
  }

  void _sync() {
    final level = _reduced ? widget.level : null;
    if (!identical(level, _levelHeard)) {
      _levelHeard?.removeListener(_still);
      _levelHeard = level?..addListener(_still);
    }
    final motion = _reduced ? widget.motion : null;
    if (!identical(motion, _motionHeard)) {
      _motionHeard?.removeListener(_still);
      _motionHeard = motion?..addListener(_still);
    }
    if (_reduced) {
      if (_ticker.isActive) _ticker.stop();
      _still();
      return;
    }
    final run = widget.active ? !widget.paused : _engine.visible;
    if (run && !_ticker.isActive) {
      _last = null;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _still() {
    _engine.still(
      _config,
      input: widget.level?.value ?? 0,
      motion: widget.motion?.value ?? VoiceBeamMotion.rest,
      active: widget.active,
    );
    _repaint.notify();
  }

  void _tick(Duration elapsed) {
    final last = _last;
    _last = elapsed;
    final dt = last == null ? 1 / 60 : ((elapsed - last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _engine.step(
      _config,
      dt: dt,
      input: widget.level?.value ?? 0,
      motion: widget.motion?.value ?? VoiceBeamMotion.rest,
      active: widget.active,
      frozen: widget.paused,
    );
    _repaint.notify();
    if (!widget.active && !_engine.visible) _ticker.stop();
  }

  @override
  void dispose() {
    _levelHeard?.removeListener(_still);
    _motionHeard?.removeListener(_still);
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: VoiceGlowPainter(renderer: _renderer, engine: _engine, config: _config, repaint: _repaint),
              ),
            ),
          ),
        ),
        if (widget.foreground case final foreground?) Positioned.fill(child: foreground),
      ],
    );
  }
}

class _Repaint extends ChangeNotifier {
  void notify() => notifyListeners();
}
