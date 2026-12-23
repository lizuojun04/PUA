// Portions derived from Libraries.dev Border beam (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/motion.dart';
import 'beam_data.dart';
import 'beam_engine.dart';
import 'beam_painter.dart';

export 'beam_data.dart' show BeamPalette, BorderBeamColorVariant, BorderBeamSize, BorderBeamTheme;

class BorderBeam extends StatefulWidget {
  const BorderBeam({
    super.key,
    required this.child,
    this.size = BorderBeamSize.md,
    this.colorVariant,
    this.theme,
    this.staticColors,
    this.duration,
    this.active = true,
    this.borderRadius,
    this.brightness,
    this.saturation,
    this.hueRange = 30,
    this.hueShift = 0,
    this.glowSize = 1,
    this.strength = 1,
    this.onActivate,
    this.onDeactivate,
  });

  final Widget child;

  final BorderBeamSize size;

  final BorderBeamColorVariant? colorVariant;

  final BorderBeamTheme? theme;

  final bool? staticColors;

  final double? duration;

  final bool active;

  final double? borderRadius;

  final double? brightness;

  final double? saturation;

  final double hueRange;

  final double hueShift;

  final double glowSize;

  final double strength;

  final VoidCallback? onActivate;

  final VoidCallback? onDeactivate;

  @override
  State<BorderBeam> createState() => _BorderBeamState();
}

class _BorderBeamState extends State<BorderBeam> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _frame = BeamFrame();

  double _clock = 0;
  double _clockBase = 0;
  BeamFade _fade = BeamFade.off;

  bool _shown = false;
  bool _announced = false;
  bool _reduced = false;
  bool _started = false;

  BeamConfig? _config;
  BeamPainter? _over;
  BeamPainter? _under;
  Color? _seed;
  BeamPalette? _seedPalette;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.reduced(context);
    if (!_started) {
      _started = true;
      _reduced = reduced;
      if (widget.active) _switch(true);
    } else if (reduced != _reduced) {
      _reduced = reduced;
      _drive();
    }
  }

  @override
  void didUpdateWidget(BorderBeam oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) _switch(widget.active);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _switch(bool on) {
    final from = _fade.at(_clock);
    final duration = _reduced ? 0.0 : (on ? beamFadeIn : beamFadeOut);
    _fade = BeamFade(from, on ? 1 : 0, _clock, duration);
    _announced = false;
    if (on) _shown = true;
    _drive();
  }

  void _drive() {
    if (!_shown || _reduced) {
      if (_ticker.isActive) {
        _ticker.stop();
        _clockBase = _clock;
      }
    }
    if (!_shown) return;
    if (_reduced) {
      final on = _fade.to > 0;
      _fade = BeamFade(_fade.to, _fade.to, _clock, 0);
      _frame.set(_clock, _fade.to, still: true);
      if (!on) _shown = false;
      if (!_announced) {
        _announced = true;
        final callback = on ? widget.onActivate : widget.onDeactivate;
        if (callback != null) SchedulerBinding.instance.addPostFrameCallback((_) => callback());
      }
      return;
    }
    if (!_ticker.isActive) {
      _clockBase = _clock;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    _clock = _clockBase + elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final fade = _fade.at(_clock);
    if (_fade.doneAt(_clock)) {
      if (_fade.to == 0) {
        _ticker.stop();
        _clockBase = _clock;
        _frame.set(_clock, 0);
        setState(() => _shown = false);
        widget.onDeactivate?.call();
        return;
      }
      if (!_announced) {
        _announced = true;
        widget.onActivate?.call();
      }
    }
    var t = _clock;
    if (_config!.size.isPulse && _clock - _frame.t < 1 / 30 - 0.002) t = _frame.t;
    _frame.set(t, fade);
  }

  BeamConfig _resolve(BuildContext context) {
    final w = widget;
    final theme = Theme.of(context);
    final dark = switch (w.theme) {
      null => theme.brightness == Brightness.dark,
      BorderBeamTheme.dark => true,
      BorderBeamTheme.light => false,
    };
    final variant = w.colorVariant;
    final BeamPalette palette;
    if (variant != null) {
      palette = variant.palette;
    } else {
      final seed = theme.colorScheme.primary;
      if (seed != _seed) {
        _seed = seed;
        _seedPalette = BeamPalette.fromSeed(seed);
      }
      palette = _seedPalette!;
    }
    final mono = variant == BorderBeamColorVariant.mono;
    final preset = BeamThemePreset.of(w.size, dark: dark);
    return BeamConfig(
      size: w.size,
      palette: palette,
      mono: mono,
      dark: dark,
      staticColors: mono || (w.staticColors ?? (variant == null && w.size.isPulse)),
      duration: w.duration ?? beamDefaultDuration(w.size),
      radius: w.borderRadius ?? beamDefaultRadius(w.size),
      brightness: w.brightness ?? preset.brightness,
      saturation: w.saturation ?? preset.saturation,
      hueRange: w.size == BorderBeamSize.line ? math.min(w.hueRange, 13) : w.hueRange,
      hueShift: w.hueShift,
      glowSize: w.glowSize,
      strength: w.strength.clamp(0.0, 1.0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = _resolve(context);
    if (config != _config) {
      _config = config;
      _over = BeamPainter(config, _frame);
      _under = config.size == BorderBeamSize.pulseOutside ? BeamPainter(config, _frame, behind: true) : null;
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: _shown ? _under : null,
        foregroundPainter: _shown ? _over : null,
        willChange: _shown && !_reduced,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}
