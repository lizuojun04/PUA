// Portions derived from Libraries.dev Gooey (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../theme/motion.dart';
import 'liquid_engine.dart';
import 'liquid_style.dart';
import 'liquid_transition.dart';

class Liquid extends StatefulWidget {
  const Liquid({
    super.key,
    this.blur = 6,
    this.contrast = 18,
    this.fill,
    this.shadows = const [],
    this.filterPadding = 24,
    required this.child,
  });

  final double blur;

  final double contrast;

  final Color? fill;

  final List<LiquidShadow> shadows;

  final double filterPadding;

  final Widget child;

  static double interceptFor(double contrast) => ((0.5 - contrast * (5 / 12)) * 100).round() / 100;

  static double slopeFor(double contrast, double blur, double devicePixelRatio) =>
      math.max(contrast, blur * devicePixelRatio / 0.39);

  @visibleForTesting
  static bool debugLastPaintUsedStaticFastPath = false;

  @override
  State<Liquid> createState() => _LiquidState();
}

class _LiquidState extends State<Liquid> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  late final LiquidEngine _engine = LiquidEngine(onActive: _wake);

  void _wake() {
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration _) {
    if (_engine.clean > 30) {
      _ticker.stop();
      _engine.sleep();
      return;
    }
    _engine.group?.markNeedsPaint();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: _LiquidScope(
        engine: _engine,
        child: _LiquidLayer(
          engine: _engine,
          blur: widget.blur,
          contrast: widget.contrast,
          fill: widget.fill ?? LiquidPalette.of(context).surface,
          shadows: widget.shadows,
          filterPadding: widget.filterPadding,
          reduced: AppMotion.reduced(context),
          devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? View.of(context).devicePixelRatio,
          child: widget.child,
        ),
      ),
    );
  }
}

class _LiquidScope extends InheritedWidget {
  const _LiquidScope({required this.engine, required super.child});

  final LiquidEngine engine;

  static LiquidEngine of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_LiquidScope>();
    if (scope == null) throw FlutterError('A LiquidItem must be placed inside a Liquid group.');
    return scope.engine;
  }

  @override
  bool updateShouldNotify(_LiquidScope oldWidget) => oldWidget.engine != engine;
}

class LiquidItem extends StatefulWidget {
  const LiquidItem({
    super.key,
    this.effect = LiquidEffect.morph,
    this.x = 0,
    this.y = 0,
    this.scale = 1,
    this.transition = LiquidTransition.smooth,
    this.delay = Duration.zero,
    this.move = const MoveTuning(),
    this.bend = const BendTuning(),
    this.radius = BorderRadius.zero,
    required this.child,
  });

  final LiquidEffect effect;

  final double x;
  final double y;
  final double scale;

  final LiquidTransition transition;

  final Duration delay;

  final MoveTuning move;
  final BendTuning bend;
  final BorderRadius radius;
  final Widget child;

  @override
  State<LiquidItem> createState() => _LiquidItemState();
}

class _LiquidItemState extends State<LiquidItem> with SingleTickerProviderStateMixin {
  Ticker? _ticker;

  late double _x = widget.x;
  late double _y = widget.y;
  late double _s = widget.scale;
  double _fx = 0;
  double _fy = 0;
  double _fs = 1;
  LiquidTiming _timing = LiquidTiming.instant;
  Duration _delay = Duration.zero;

  @override
  void didUpdateWidget(LiquidItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.x == widget.x && oldWidget.y == widget.y && oldWidget.scale == widget.scale) return;
    final timing = widget.transition.resolve(reduced: AppMotion.reduced(context));
    if (timing.duration <= Duration.zero || (_x == widget.x && _y == widget.y && _s == widget.scale)) {
      _ticker?.stop();
      _x = widget.x;
      _y = widget.y;
      _s = widget.scale;
      return;
    }
    _fx = _x;
    _fy = _y;
    _fs = _s;
    _timing = timing;
    _delay = widget.delay;
    final ticker = _ticker ??= createTicker(_tick);
    ticker
      ..stop()
      ..start();
  }

  void _tick(Duration elapsed) {
    final p = ((elapsed - _delay).inMicroseconds / _timing.duration.inMicroseconds).clamp(0.0, 1.0);
    final e = _timing.curve.transform(p);
    setState(() {
      _x = _fx + (widget.x - _fx) * e;
      _y = _fy + (widget.y - _fy) * e;
      _s = _fs + (widget.scale - _fs) * e;
    });
    if (p >= 1) _ticker!.stop();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final marker = _LiquidMarker(
      engine: _LiquidScope.of(context),
      effect: widget.effect,
      radius: widget.radius,
      move: switch (widget.effect) {
        LiquidEffect.morph => null,
        LiquidEffect.move => widget.move.resolve(),
        LiquidEffect.bend => widget.bend.resolve(),
      },
      child: widget.child,
    );
    if (widget.effect != LiquidEffect.morph) return marker;
    return Transform(
      transform: Matrix4(_s, 0, 0, 0, 0, _s, 0, 0, 0, 0, 1, 0, _x, _y, 0, 1),
      alignment: Alignment.center,
      child: marker,
    );
  }
}

class _LiquidMarker extends SingleChildRenderObjectWidget {
  const _LiquidMarker({
    required this.engine,
    required this.effect,
    required this.radius,
    required this.move,
    required super.child,
  });

  final LiquidEngine engine;
  final LiquidEffect effect;
  final BorderRadius radius;
  final LiquidMoveOptions? move;

  @override
  _RenderLiquidMarker createRenderObject(BuildContext context) =>
      _RenderLiquidMarker(engine: engine, effect: effect, radius: radius, move: move);

  @override
  void updateRenderObject(BuildContext context, _RenderLiquidMarker renderObject) {
    renderObject
      ..engine = engine
      ..configure(effect, radius, move);
  }
}

class _RenderLiquidMarker extends RenderProxyBox {
  _RenderLiquidMarker({
    required this._engine,
    required LiquidEffect effect,
    required BorderRadius radius,
    required LiquidMoveOptions? move,
  }) {
    blob = LiquidBlob(box: this, effect: effect, radius: radius, move: move);
  }

  late final LiquidBlob blob;
  LiquidEngine _engine;

  set engine(LiquidEngine value) {
    if (value == _engine) return;
    if (attached) {
      _engine.remove(blob);
      value.add(blob);
    }
    _engine = value;
  }

  void configure(LiquidEffect effect, BorderRadius radius, LiquidMoveOptions? move) {
    if (effect == blob.effect && radius == blob.radius && move == blob.move) return;
    blob
      ..effect = effect
      ..radius = radius
      ..move = move;
    _engine.group?.markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _engine.add(blob);
  }

  @override
  void detach() {
    _engine.remove(blob);
    super.detach();
  }
}

class _LiquidLayer extends SingleChildRenderObjectWidget {
  const _LiquidLayer({
    required this.engine,
    required this.blur,
    required this.contrast,
    required this.fill,
    required this.shadows,
    required this.filterPadding,
    required this.reduced,
    required this.devicePixelRatio,
    required super.child,
  });

  final LiquidEngine engine;
  final double blur;
  final double contrast;
  final Color fill;
  final List<LiquidShadow> shadows;
  final double filterPadding;
  final bool reduced;
  final double devicePixelRatio;

  @override
  _RenderLiquid createRenderObject(BuildContext context) => _RenderLiquid(
    engine: engine,
    blur: blur,
    contrast: contrast,
    fill: fill,
    shadows: shadows,
    filterPadding: filterPadding,
    reduced: reduced,
    devicePixelRatio: devicePixelRatio,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderLiquid renderObject) {
    renderObject
      ..blur = blur
      ..contrast = contrast
      ..fill = fill
      ..shadows = shadows
      ..filterPadding = filterPadding
      ..reduced = reduced
      ..devicePixelRatio = devicePixelRatio;
  }
}

class _RenderLiquid extends RenderProxyBox {
  _RenderLiquid({
    required this._engine,
    required this._blur,
    required this._contrast,
    required Color fill,
    required this._shadows,
    required this._filterPadding,
    required bool reduced,
    required this._devicePixelRatio,
  }) {
    _fill = fill;
    _shape.color = fill.withValues(alpha: 1);
    _engine.reduced = reduced;
  }

  final LiquidEngine _engine;

  double get blur => _blur;
  double _blur;
  set blur(double value) {
    if (value == _blur) return;
    _blur = value;
    _invalidate();
  }

  double get contrast => _contrast;
  double _contrast;
  set contrast(double value) {
    if (value == _contrast) return;
    _contrast = value;
    _invalidate();
  }

  double get devicePixelRatio => _devicePixelRatio;
  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    _invalidate();
  }

  List<LiquidShadow> get shadows => _shadows;
  List<LiquidShadow> _shadows;
  set shadows(List<LiquidShadow> value) {
    if (listEquals(value, _shadows)) return;
    _shadows = value;
    _invalidate();
  }

  double get filterPadding => _filterPadding;
  double _filterPadding;
  set filterPadding(double value) {
    if (value == _filterPadding) return;
    _filterPadding = value;
    markNeedsPaint();
  }

  final _shape = Paint();
  final _layer = Paint();
  final _isolate = Paint();

  final _blurLayer = Paint();
  Color _fill = const Color(0xFFFFFFFF);
  set fill(Color value) {
    if (value == _fill) return;
    _fill = value;
    _shape.color = value.withValues(alpha: 1);
    _invalidate();
  }

  set reduced(bool value) {
    if (value == _engine.reduced) return;
    _engine.reduced = value;
    markNeedsPaint();
  }

  List<_Pass>? _passes;

  void _invalidate() {
    _passes = null;
    markNeedsPaint();
  }

  static ColorFilter _alpha(double slope, double intercept) => ColorFilter.matrix(<double>[
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, slope, intercept * 255,
  ]);

  static final _binarize = _alpha(60, -29.5);

  static ui.ImageFilter _blurOf(double sigma) =>
      ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal);

  static ui.ImageFilter _then(ui.ImageFilter inner, ui.ImageFilter outer) =>
      ui.ImageFilter.compose(outer: outer, inner: inner);

  List<_Pass> _build() {
    _blurLayer.imageFilter = _blurOf(_blur);
    final slope = Liquid.slopeFor(_contrast, _blur, _devicePixelRatio);
    final ui.ImageFilter goo = _alpha(slope, Liquid.interceptFor(slope));
    final bin = _then(goo, _binarize);
    _layer.imageFilter = _then(goo, ColorFilter.mode(_fill, BlendMode.srcIn));
    ui.ImageFilter morph(ui.ImageFilter src, double spread, {required bool grow}) => _then(
      src,
      grow
          ? ui.ImageFilter.dilate(radiusX: spread, radiusY: spread)
          : ui.ImageFilter.erode(radiusX: spread, radiusY: spread),
    );
    final outer = <_Pass>[];
    final inset = <_Pass>[];
    for (final s in _shadows) {
      if (s.inset) {
        var cut = bin;
        if (s.spread != 0) cut = morph(cut, s.spread.abs(), grow: s.spread < 0);
        if (s.blur > 0) cut = _then(cut, _blurOf(s.blur / 2));
        inset.add(
          _Pass(
            Paint()..imageFilter = _then(bin, ColorFilter.mode(s.color, BlendMode.srcIn)),
            s.offset,
            cut: Paint()
              ..blendMode = BlendMode.dstOut
              ..imageFilter = cut,
          ),
        );
      } else {
        var src = s.spread != 0 ? morph(bin, s.spread.abs(), grow: s.spread > 0) : goo;
        src = _then(src, ColorFilter.mode(s.color, BlendMode.srcIn));
        if (s.blur > 0) src = _then(src, _blurOf(s.blur / 2));
        final reach = math.max(s.offset.dx.abs(), s.offset.dy.abs()) + s.blur * 1.5 + math.max(0, s.spread);
        outer.add(_Pass(Paint()..imageFilter = src, s.offset, reach: reach));
      }
    }
    return [...outer.reversed, _Pass(_layer, Offset.zero), ...inset];
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _engine.group = this;
  }

  @override
  void detach() {
    if (_engine.group == this) _engine.group = null;
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_engine.blobs.isNotEmpty) {
      _engine.step(this, SchedulerBinding.instance.currentFrameTimeStamp);
      _paintLiquid(context.canvas, offset);
    }
    super.paint(context, offset);
  }

  RRect? _staticRRect() {
    if (!_engine.asleep) return null;
    LiquidBlob? single;
    for (final blob in _engine.blobs) {
      if (!blob.box.hasSize) continue;
      if (single != null) return null;
      single = blob;
    }
    if (single == null) return null;
    final body = single.body;
    if (body != null) {
      if (body.hasTail || body.stretch != 0 || body.bending) return null;
      if (body.w <= 0 || body.h <= 0) return null;
      if (_blur > 0 && body.paintR < _blur) return null;
      return RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(body.cx, body.cy), width: body.w, height: body.h),
        Radius.circular(body.paintR),
      );
    }
    final size = single.box.size;
    if (size.width <= 0 || size.height <= 0) return null;
    final f = MatrixUtils.transformRect(single.box.getTransformTo(this), Offset.zero & size);
    final rrect = _blobRRect(f, single.radius, size.width);
    if (_blur > 0 &&
        (rrect.tlRadiusX < _blur ||
            rrect.trRadiusX < _blur ||
            rrect.brRadiusX < _blur ||
            rrect.blRadiusX < _blur)) {
      return null;
    }
    return rrect;
  }

  static RRect _blobRRect(Rect f, BorderRadius radius, double baseW) {
    final s = baseW > 0 ? f.width / baseW : 1.0;
    var tl = math.max(0.0, radius.topLeft.x * s);
    var tr = math.max(0.0, radius.topRight.x * s);
    var br = math.max(0.0, radius.bottomRight.x * s);
    var bl = math.max(0.0, radius.bottomLeft.x * s);
    if (tl == tr && tr == br && br == bl) {
      return RRect.fromRectAndRadius(f, Radius.circular(pillRadius(tl, f.width, f.height)));
    }
    final k = [
      1.0,
      f.width / math.max(1e-6, tl + tr),
      f.width / math.max(1e-6, bl + br),
      f.height / math.max(1e-6, tl + bl),
      f.height / math.max(1e-6, tr + br),
    ].reduce(math.min);
    return RRect.fromRectAndCorners(
      f,
      topLeft: Radius.circular(tl * k),
      topRight: Radius.circular(tr * k),
      bottomRight: Radius.circular(br * k),
      bottomLeft: Radius.circular(bl * k),
    );
  }

  void _paintStatic(Canvas canvas, Offset offset, RRect rrect) {
    canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    for (var i = _shadows.length - 1; i >= 0; i--) {
      final s = _shadows[i];
      if (s.inset) continue;
      final shadowRect = (s.spread == 0 ? rrect : rrect.inflate(s.spread)).shift(s.offset);
      if (shadowRect.width <= 0 || shadowRect.height <= 0) continue;
      final paint = Paint()..color = s.color;
      if (s.blur > 0) paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, s.blur / 2);
      canvas.drawRRect(shadowRect, paint);
    }
    canvas.drawRRect(rrect, Paint()..color = _fill);
    for (final s in _shadows) {
      if (!s.inset) continue;
      final paint = Paint()..color = s.color;
      if (s.blur > 0) paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, s.blur / 2);
      final cut = (s.spread == 0 ? rrect : rrect.deflate(s.spread)).shift(s.offset);
      canvas
        ..save()
        ..clipRRect(rrect);
      if (cut.width <= 0 || cut.height <= 0) {
        canvas.drawRRect(rrect, paint);
      } else {
        final pad = s.blur * 3 + s.offset.dx.abs() + s.offset.dy.abs() + s.spread.abs() + 8;
        final band = Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rrect.outerRect.inflate(pad))
          ..addRRect(cut);
        canvas.drawPath(band, paint);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  void _paintLiquid(Canvas canvas, Offset offset) {
    if (_staticRRect() case final rrect?) {
      assert(() {
        Liquid.debugLastPaintUsedStaticFastPath = true;
        return true;
      }());
      _paintStatic(canvas, offset, rrect);
      return;
    }
    assert(() {
      Liquid.debugLastPaintUsedStaticFastPath = false;
      return true;
    }());
    final passes = _passes ??= _build();
    final region = (Offset.zero & size).inflate((_blur * 3 + _filterPadding).ceilToDouble());
    canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    for (final pass in passes) {
      final cut = pass.cut;
      final bounds = region.inflate(pass.reach);
      if (cut == null) {
        _shapes(canvas, bounds, pass.paint, pass.offset);
      } else {
        canvas.saveLayer(bounds, _isolate);
        _shapes(canvas, bounds, pass.paint, Offset.zero);
        _shapes(canvas, bounds, cut, pass.offset);
        canvas.restore();
      }
    }
    canvas.restore();
  }

  void _shapes(Canvas canvas, Rect bounds, Paint layer, Offset shift) {
    canvas
      ..saveLayer(bounds, layer)
      ..saveLayer(bounds, _blurLayer);
    if (shift != Offset.zero) canvas.translate(shift.dx, shift.dy);
    _engine.paint(canvas, _shape);
    canvas
      ..restore()
      ..restore();
  }
}

class _Pass {
  _Pass(this.paint, this.offset, {this.cut, this.reach = 0});

  final Paint paint;
  final Offset offset;
  final Paint? cut;

  final double reach;
}
