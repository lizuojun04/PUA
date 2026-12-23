import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class DshUiEqualRow extends MultiChildRenderObjectWidget {
  const DshUiEqualRow({
    super.key,
    required this.flex,
    required this.stretch,
    this.gap = 0,
    this.align = CrossAxisAlignment.start,
    required super.children,
  }) : assert(flex.length == children.length && stretch.length == children.length);

  final List<int> flex;

  final List<bool> stretch;
  final double gap;

  final CrossAxisAlignment align;

  @override
  RenderDshUiEqualRow createRenderObject(BuildContext context) => RenderDshUiEqualRow(
    flex: flex,
    stretch: stretch,
    gap: gap,
    align: align,
    textDirection: Directionality.of(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderDshUiEqualRow renderObject) {
    renderObject
      ..flex = flex
      ..stretch = stretch
      ..gap = gap
      ..align = align
      ..textDirection = Directionality.of(context);
  }
}

class _EqualRowParentData extends ContainerBoxParentData<RenderBox> {}

class RenderDshUiEqualRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _EqualRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _EqualRowParentData> {
  RenderDshUiEqualRow({
    required this._flex,
    required this._stretch,
    required this._gap,
    required this._align,
    required this._textDirection,
  });

  List<int> _flex;
  set flex(List<int> value) {
    if (listEquals(value, _flex)) return;
    _flex = value;
    markNeedsLayout();
  }

  List<bool> _stretch;
  set stretch(List<bool> value) {
    if (listEquals(value, _stretch)) return;
    _stretch = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  CrossAxisAlignment _align;
  set align(CrossAxisAlignment value) {
    if (value == _align) return;
    _align = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _EqualRowParentData) child.parentData = _EqualRowParentData();
  }

  int _weight(int i) => i < _flex.length ? math.max(1, _flex[i]) : 1;
  bool _stretches(int i) => i < _stretch.length && _stretch[i];

  List<double> _widths(double maxWidth) {
    final count = childCount;
    if (count == 0) return const [];
    final total = [for (var i = 0; i < count; i++) _weight(i)].fold(0, (a, b) => a + b);
    final free = math.max(0.0, maxWidth - _gap * (count - 1));
    final perFlex = free / total;
    return [for (var i = 0; i < count; i++) perFlex * _weight(i)];
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    var sum = 0.0;
    var child = firstChild;
    while (child != null) {
      sum += child.getMinIntrinsicWidth(height);
      child = childAfter(child);
    }
    return sum + _gap * math.max(0, childCount - 1);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    var sum = 0.0;
    var child = firstChild;
    while (child != null) {
      sum += child.getMaxIntrinsicWidth(height);
      child = childAfter(child);
    }
    return sum + _gap * math.max(0, childCount - 1);
  }

  double _intrinsicHeight(double width, double Function(RenderBox child, double width) measure) {
    if (!width.isFinite) return 0;
    final widths = _widths(width);
    var height = 0.0;
    var child = firstChild;
    var i = 0;
    while (child != null) {
      height = math.max(height, measure(child, widths[i++]));
      child = childAfter(child);
    }
    return height;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (child, w) => child.getMinIntrinsicHeight(w));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (child, w) => child.getMaxIntrinsicHeight(w));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    if (!constraints.hasBoundedWidth) return constraints.smallest;
    final widths = _widths(constraints.maxWidth);
    var height = 0.0;
    var child = firstChild;
    var i = 0;
    while (child != null) {
      final size = child.getDryLayout(
        BoxConstraints(minWidth: widths[i], maxWidth: widths[i], maxHeight: constraints.maxHeight),
      );
      height = math.max(height, size.height);
      i++;
      child = childAfter(child);
    }
    return constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  void performLayout() {
    final constraints = this.constraints;
    if (!constraints.hasBoundedWidth) {
      var x = 0.0;
      var height = 0.0;
      var child = firstChild;
      while (child != null) {
        child.layout(BoxConstraints(maxHeight: constraints.maxHeight), parentUsesSize: true);
        (child.parentData! as _EqualRowParentData).offset = Offset(x, 0);
        x += child.size.width + _gap;
        height = math.max(height, child.size.height);
        child = childAfter(child);
      }
      size = constraints.constrain(Size(math.max(0, x - _gap), height));
      return;
    }
    final widths = _widths(constraints.maxWidth);
    var height = 0.0;
    var child = firstChild;
    var i = 0;
    while (child != null) {
      child.layout(
        BoxConstraints(minWidth: widths[i], maxWidth: widths[i], maxHeight: constraints.maxHeight),
        parentUsesSize: true,
      );
      height = math.max(height, child.size.height);
      i++;
      child = childAfter(child);
    }
    height = constraints.constrainHeight(height);
    child = firstChild;
    i = 0;
    while (child != null) {
      if (_stretches(i) && child.size.height < height) {
        child.layout(
          BoxConstraints(
            minWidth: widths[i],
            maxWidth: widths[i],
            minHeight: height,
            maxHeight: math.max(height, constraints.maxHeight),
          ),
          parentUsesSize: true,
        );
      }
      i++;
      child = childAfter(child);
    }
    final rtl = _textDirection == TextDirection.rtl;
    var x = 0.0;
    child = firstChild;
    i = 0;
    while (child != null) {
      final h = child.size.height;
      final y = _stretches(i)
          ? 0.0
          : switch (_align) {
              CrossAxisAlignment.center => (height - h) / 2,
              CrossAxisAlignment.end => height - h,
              _ => 0.0,
            };
      final left = rtl ? constraints.maxWidth - x - widths[i] : x;
      (child.parentData! as _EqualRowParentData).offset = Offset(left, y);
      x += widths[i] + _gap;
      i++;
      child = childAfter(child);
    }
    size = constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class DshUiCellFill extends SingleChildRenderObjectWidget {
  const DshUiCellFill({super.key, required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCellFill();
}

class _RenderCellFill extends RenderShiftedBox {
  _RenderCellFill() : super(null);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return constraints.constrain(child.getDryLayout(constraints.copyWith(minHeight: 0)));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset.zero;
    size = constraints.constrain(child.size);
  }
}
