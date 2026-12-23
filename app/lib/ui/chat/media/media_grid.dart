import 'dart:math' as math;

import 'package:flutter/widgets.dart';

abstract final class MediaGridMetrics {
  static const gap = 4.0;

  static const outerRadius = 20.0;

  static const innerRadius = 8.0;

  static const maxHeight = 480.0;

  static const windowShare = 0.6;

  static const wide = 1.25;

  static double maxHeightFor(double windowHeight) => math.min(maxHeight, windowShare * windowHeight);
}

class MediaGridLayout {
  const MediaGridLayout(this.size, this.cells);

  final Size size;
  final List<Rect> cells;

  BorderRadius radiusOf(int cell) {
    final r = cells[cell];
    const eps = 0.5;
    Radius corner(bool outer) => Radius.circular(outer ? MediaGridMetrics.outerRadius : MediaGridMetrics.innerRadius);
    final left = r.left < eps;
    final top = r.top < eps;
    final right = (size.width - r.right).abs() < eps;
    final bottom = (size.height - r.bottom).abs() < eps;
    return BorderRadius.only(
      topLeft: corner(left && top),
      topRight: corner(right && top),
      bottomLeft: corner(left && bottom),
      bottomRight: corner(right && bottom),
    );
  }
}

MediaGridLayout layoutMediaGrid({
  required int count,
  required double aspect,
  required double width,
  required double maxHeight,
}) {
  final a = aspect.isFinite && aspect > 0 ? aspect : 1.0;
  final n = math.max(1, count);
  final full = _layout(n, a, width);
  if (full.size.height <= maxHeight + 0.01) return full;
  final half = _layout(n, a, width / 2);
  final slope = (full.size.height - half.size.height) / (width / 2);
  if (slope <= 0) return full;
  final fitted = width - (full.size.height - maxHeight) / slope;
  return _layout(n, a, math.max(0, fitted));
}

MediaGridLayout _layout(int n, double a, double width) {
  const gap = MediaGridMetrics.gap;
  final wideBatch = a >= MediaGridMetrics.wide;
  List<Rect> cells;
  switch (n) {
    case 1:
      cells = [Rect.fromLTWH(0, 0, width, width / a)];
    case 2 || 3 when wideBatch:
      final h = width / a;
      cells = [for (var i = 0; i < n; i++) Rect.fromLTWH(0, i * (h + gap), width, h)];
    case 2:
      final w = (width - gap) / 2;
      cells = [Rect.fromLTWH(0, 0, w, w / a), Rect.fromLTWH(w + gap, 0, w, w / a)];
    case 3:
      final small = (width - gap - gap * a) / 3;
      final large = width - gap - small;
      cells = [
        Rect.fromLTWH(0, 0, large, large / a),
        Rect.fromLTWH(large + gap, 0, small, small / a),
        Rect.fromLTWH(large + gap, small / a + gap, small, small / a),
      ];
    default:
      final w = (width - gap) / 2;
      final h = w / a;
      cells = [for (var i = 0; i < n; i++) Rect.fromLTWH((i % 2) * (w + gap), (i ~/ 2) * (h + gap), w, h)];
  }
  final size = Size(cells.map((r) => r.right).reduce(math.max), cells.map((r) => r.bottom).reduce(math.max));
  return MediaGridLayout(size, cells);
}

Size singleMediaSize({required double aspect, required double width, required double maxHeight}) =>
    layoutMediaGrid(count: 1, aspect: aspect, width: width, maxHeight: maxHeight).size;
