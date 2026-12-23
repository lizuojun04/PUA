// Portions derived from Libraries.dev Image (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../theme/motion.dart';
import 'cycle.dart';
import 'field.dart';
import 'presets.dart';
import 'renderer.dart';
import 'reveal.dart';

export 'cycle.dart' show ImageGenerationPhase;
export 'presets.dart' show ImageGenerationPreset;

class ImageGeneration extends StatefulWidget {
  const ImageGeneration({
    super.key,
    this.image,
    this.generating = false,
    this.preset = ImageGenerationPreset.pixelsOrganic,
    this.themed = true,
    this.colors,
    this.cardBg,
    this.brightness,
    this.strength = 1,
    this.speed = 1,
    this.pixelScale = 1,
    this.paused = false,
    this.frameRate = 10,
    this.tintFromImage = true,
    this.borderRadius,
    this.onPhase,
    this.onImageError,
    this.child,
  });

  final ImageProvider? image;

  final bool generating;

  final ImageGenerationPreset preset;

  final bool themed;

  final List<Color?>? colors;

  final Color? cardBg;

  final Brightness? brightness;

  final double strength;

  final double speed;

  final double pixelScale;

  final bool paused;

  final double frameRate;

  final bool tintFromImage;

  final BorderRadius? borderRadius;

  final ValueChanged<ImageGenerationPhase>? onPhase;

  final ImageErrorListener? onImageError;

  final Widget? child;

  @visibleForTesting
  static int? debugSeed;

  @override
  State<ImageGeneration> createState() => _ImageGenerationState();
}

class _ImageGenerationState extends State<ImageGeneration> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _renderer = FxRenderer();

  final _frame = ValueNotifier<int>(0);
  late final math.Random _random = math.Random(ImageGeneration.debugSeed);
  late final FxReveal _reveal = FxReveal(now: () => _clockMs, random: _random);
  late final FxCycle _cycle = FxCycle(reveal: _reveal, load: _load, onPhase: _onCyclePhase, onError: _onLoadError);

  late double _time = _random.nextDouble() * 1000;

  double _clockMs = 0;
  double _tickerBase = 0;
  double _lastFrameMs = 0;
  double _lastTickMs = 0;
  Size _size = Size.zero;
  bool _reduced = false;

  late Brightness _brightness;
  late FxPresetMode _mode;
  late FxLook _look;
  late FxField _field;
  double? _fieldStrength;

  FxLook? _tint;
  ImageGenerationPreset? _churnPreset;

  RevealImage? _still;
  ImageProvider? _stillSrc;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    FxPrograms.load().then((_) {
      if (mounted) _frame.value++;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = AppMotion.reduced(context);
    if (reduced != _reduced) {
      _reduced = reduced;
      if (reduced) {
        _cycle.stop();
        _tint = null;
        _churnPreset = null;
      } else {
        _stillSrc = null;
        _still?.dispose();
        _still = null;
      }
    }
    _sync();
  }

  @override
  void didUpdateWidget(ImageGeneration oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _cycle.dispose();
    _reveal.dispose();
    _renderer.dispose();
    _still?.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _sync() {
    if (_reduced) {
      _syncStill();
      return;
    }
    final img = widget.image;
    final phase = _reveal.phase;
    final shown = phase == RevealPhase.reveal || phase == RevealPhase.hold;
    if (img != null && !widget.generating) {
      if (_cycle.currentSrc != img) {
        if (shown) {
          _regenerate();
        } else if (phase != RevealPhase.hide) {
          _cycle.triggerOnce(img);
        }
      }
    } else if (widget.generating && shown) {
      _regenerate();
    } else if (img == null && !widget.generating && (shown || phase == RevealPhase.boil)) {
      _cycle.triggerHide();
    } else {
      _cycle.cancel();
    }
    _updateTicker();
  }

  void _regenerate() {
    final authored = widget.preset;
    final churn = authored.isPixelChurn
        ? null
        : (_random.nextBool() ? ImageGenerationPreset.pixelsMechanic : ImageGenerationPreset.pixelsOrganic);
    final pixels = widget.tintFromImage ? _reveal.image?.tintPixels : null;
    final tint = pixels == null ? null : sampleTint(pixels, (churn ?? authored).mode(_brightness).colors);
    setState(() {
      if (tint != null) _tint = tint;
      if (churn != null) _churnPreset = churn;
    });
    _cycle.triggerBoil();
  }

  void _onCyclePhase(ImageGenerationPhase phase, ImageProvider? src) {
    if (phase == ImageGenerationPhase.visible && (_tint != null || _churnPreset != null)) {
      setState(() {
        _tint = null;
        _churnPreset = null;
      });
    }
    final onPhase = widget.onPhase;
    if (onPhase != null) {
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onPhase?.call(phase);
        });
      } else {
        onPhase(phase);
      }
    }
    if (phase == ImageGenerationPhase.idle) {
      _sync();
    } else {
      _updateTicker();
    }
  }

  void _onLoadError(Object error, StackTrace? stack) {
    if (!mounted) return;
    final onError = widget.onImageError;
    if (onError != null) {
      onError(error, stack);
    } else {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'image generation',
          context: ErrorDescription('decoding the generated image'),
        ),
      );
    }
  }

  Future<RevealImage> _load(ImageProvider src) {
    final completer = Completer<RevealImage>();
    final stream = src.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        completer.complete(RevealImage(info.image));
      },
      onError: (error, stack) {
        stream.removeListener(listener);
        completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    return completer.future;
  }

  void _syncStill() {
    final src = widget.image != null && !widget.generating ? widget.image : null;
    if (src == _stillSrc) return;
    _stillSrc = src;
    _still?.dispose();
    _still = null;
    if (src == null) return;
    _load(src).then((img) {
      if (!mounted || _stillSrc != src) {
        img.dispose();
        return;
      }
      setState(() {
        _still?.dispose();
        _still = img;
      });
    }, onError: _onLoadError);
  }

  void _updateTicker() {
    final want = !_reduced && !widget.paused && _reveal.phase != RevealPhase.hold;
    if (want == _ticker.isActive) return;
    if (want) {
      _tickerBase = _clockMs;
      _lastTickMs = _clockMs;
      _lastFrameMs = _clockMs - 1000;
      _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final now = _tickerBase + elapsed.inMicroseconds / 1000;
    _clockMs = now;
    final interval = 1000 / widget.frameRate.clamp(1, 60);
    final since = now - _lastFrameMs;
    if (since < interval) return;
    _lastFrameMs = now - since % interval;
    _time += (now - _lastTickMs) / 1000 * widget.speed;
    _lastTickMs = now;
    if (_size.isEmpty) return;
    final before = _reveal.phase;
    _reveal.frame(
      FxFrame(mode: _mode, look: _look, size: _size, pixelScale: widget.pixelScale, time: _time, sample: _sample),
      now,
    );
    _frame.value++;
    if (widget.tintFromImage) _reveal.image?.prepareTint(_size);
    if (before == RevealPhase.hide && _reveal.phase == RevealPhase.idle) _sync();
    _updateTicker();
  }

  Uint8List? _sample(bool fresh) => _renderer.sample(fresh, _field, _mode, _look, _size, _time, widget.pixelScale);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    _brightness = widget.brightness ?? theme.brightness;
    final mode = (_churnPreset ?? widget.preset).mode(_brightness);
    final look =
        _tint ??
        (widget.themed
            ? FxLook.themed(
                mode,
                theme.colorScheme.primary,
                widget.cardBg ?? theme.colorScheme.surfaceContainerHigh,
                colors: widget.colors,
              )
            : FxLook.preset(mode, cardBg: widget.cardBg, colors: widget.colors));
    if (_fieldStrength == null || !identical(mode, _mode) || look != _look || widget.strength != _fieldStrength) {
      _mode = mode;
      _look = look;
      _fieldStrength = widget.strength;
      _field = FxField(mode, look, strength: widget.strength);
    }
    Widget result = LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        return RepaintBoundary(
          child: CustomPaint(painter: _FxPainter(this), child: const SizedBox.expand()),
        );
      },
    );
    if (widget.child case final child?) {
      result = Stack(fit: StackFit.expand, children: [result, child]);
    }
    if (widget.borderRadius case final radius?) {
      result = ClipRSuperellipse(borderRadius: radius, child: result);
    }
    return result;
  }
}

class _FxPainter extends CustomPainter {
  _FxPainter(this.s) : super(repaint: s._frame);

  final _ImageGenerationState s;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = s._look.cardBg);
    final FxOverlay? overlay;
    final double mosaic, overlayOpacity;
    if (s._reduced) {
      final still = s._still;
      overlay = still == null ? null : FxOverlayImage(still);
      mosaic = still == null ? 1 : 0;
      overlayOpacity = 1;
    } else {
      overlay = s._reveal.overlay;
      mosaic = s._reveal.shaderOpacity;
      overlayOpacity = s._reveal.overlayOpacity;
    }
    final opacity = s.widget.strength.clamp(0.0, 1.0) * mosaic;
    if (opacity > 0.001) {
      s._renderer.paintMosaic(
        canvas,
        size,
        s._field,
        s._mode,
        s._look,
        s._time,
        s.widget.pixelScale,
        opacity,
        s._frame.value,
      );
    }
    s._renderer.paintOverlay(canvas, size, overlay, overlayOpacity);
  }

  @override
  bool shouldRepaint(_FxPainter oldDelegate) => true;
}
