import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../launch/brand_glyph.g.dart';
import '../../state/app_info.dart';
import '../theme/theme.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28, this.color, this.tile = false});

  final double size;

  final Color? color;

  final bool tile;

  static const aspect = BrandGlyph.aspect;

  static final visualCentre = Offset(
    (BrandGlyph.centroid.dx - BrandGlyph.box.left) / BrandGlyph.box.width,
    (BrandGlyph.centroid.dy - BrandGlyph.box.top) / BrandGlyph.box.height,
  );

  static Offset opticalShift(double size) =>
      Offset((0.5 - visualCentre.dx) * size * aspect, (0.5 - visualCentre.dy) * size);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: AppInfo.wordmark,
      image: true,
      child: CustomPaint(
        size: tile ? Size.square(size) : Size(size * aspect, size),
        painter: _BrandPainter(tile, color),
      ),
    );
  }
}

/// Every rendering uses the same 108-unit grid as the Android foreground.
abstract final class BrandArt {
  static final tileFill = ui.Gradient.linear(
    BrandGlyph.tileStart,
    BrandGlyph.tileEnd,
    BrandGlyph.tileColors,
    BrandGlyph.tileStops,
  );

  static void draw(Canvas canvas, {Color? mono, double alpha = 1, bool cursor = true}) {
    final paint = Paint();
    void layer(Path path, Color original, double opacity) {
      final color = mono ?? original;
      paint.color = color.withValues(alpha: color.a * alpha * (mono == null ? 1 : opacity));
      canvas.drawPath(path, paint);
    }

    layer(BrandGlyph.frame, BrandGlyph.frameColor, BrandGlyph.frameOpacity);
    layer(BrandGlyph.arrow, BrandGlyph.arrowColor, BrandGlyph.arrowOpacity);
    if (cursor) layer(BrandGlyph.primary, BrandGlyph.primaryColor, BrandGlyph.primaryOpacity);
    layer(BrandGlyph.secondary, BrandGlyph.secondaryColor, BrandGlyph.secondaryOpacity);
  }
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter(this.tile, this.color);

  final bool tile;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = tile ? BrandGlyph.tileBox : BrandGlyph.box;
    canvas
      ..save()
      ..scale(size.height / box.height)
      ..translate(-box.left, -box.top);
    if (tile) {
      canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(16)), Paint()..shader = BrandArt.tileFill);
    }
    BrandArt.draw(canvas, mono: tile ? null : color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrandPainter old) => old.tile != tile || old.color != color;
}

class BrandLockup extends StatelessWidget {
  const BrandLockup({
    super.key,
    this.height = 20,
    this.fontSize,
    this.label = AppInfo.wordmark,
    this.color,
    this.glyphColor,
    this.word,
  });

  final double height;

  final double? fontSize;

  final String label;

  final Color? color;

  final Color? glyphColor;

  final Widget? word;

  static const glyphScale = 1.25;

  static const gapScale = 0.36;

  static const xHeight = 0.528;
  static const capHeight = 0.711;

  static double centreRise(String label, double size) =>
      (label.contains(RegExp('[a-z]')) ? xHeight : capHeight) * size / 2;

  static double wordInset(double size) => size * glyphScale * BrandMark.aspect + size * gapScale;

  double get _size => fontSize ?? height * 0.95;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final drawn = MediaQuery.textScalerOf(context).scale(_size);
    final glyph = drawn * glyphScale;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        _GlyphBaseline(
          baseline: glyph * BrandMark.visualCentre.dy + centreRise(label, drawn),
          child: BrandMark(size: glyph, color: glyphColor),
        ),
        SizedBox(width: drawn * gapScale),
        word ??
            Text(
              label,
              style: AppType.wordmark(size: _size, color: color ?? scheme.onSurface),
            ),
      ],
    );
  }
}

class _GlyphBaseline extends SingleChildRenderObjectWidget {
  const _GlyphBaseline({required this.baseline, required super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlyphBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderGlyphBaseline renderObject) {
    renderObject.baseline = baseline;
  }
}

class _RenderGlyphBaseline extends RenderProxyBox {
  _RenderGlyphBaseline(this._baseline);

  double _baseline;

  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => _baseline;
}
