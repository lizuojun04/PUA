import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/theme.dart';
import 'dsh_ui_chart.dart';
import 'dsh_ui_fullscreen_fill.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_style.dart';

const dshUiChartFitCategories = 12;

const dshUiChartFitCandles = 60;

class DshUiChartFull extends StatelessWidget {
  const DshUiChartFull({super.key, required this.node});

  final DshUiChart node;

  static const _hbarRow = 56.0;

  @override
  Widget build(BuildContext context) {
    final node = this.node;
    final caption = node.caption;
    Widget page(Widget chart) => caption == null
        ? chart
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              chart,
              const SizedBox(height: 12),
              Text(
                caption,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
              ),
            ],
          );
    return switch (node.kind) {
      DshUiChartKind.bar ||
      DshUiChartKind.line ||
      DshUiChartKind.area ||
      DshUiChartKind.waterfall when node.categories.length > dshUiChartFitCategories => DshUiFullscreenFill(
        builder: (height) => page(_WideChart(node: node, height: height)),
      ),
      DshUiChartKind.candlestick when node.categories.length > dshUiChartFitCandles => DshUiFullscreenFill(
        builder: (height) => page(_WideChart(node: node, height: height)),
      ),
      DshUiChartKind.gantt => DshUiFullscreenFill(
        builder: (height) => page(_WideGantt(node: node, height: height)),
      ),
      DshUiChartKind.hbar => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(child: page(_hbar(node, box.maxHeight))),
      ),
      _ => DshUiFullscreenFill(
        builder: (height) => page(DshUiChartView(chart: node, height: height)),
      ),
    };
  }

  Widget _hbar(DshUiChart node, double available) {
    final n = node.categories.length;
    final natural = math.max(DshUiMetrics.hbarRow, (node.stacked ? 1 : node.series.length) * 10.0 + 14);
    final row = (available * 0.85 / n).clamp(natural, math.max(natural, _hbarRow)).toDouble();
    return DshUiChartView(chart: node, height: row * n);
  }
}

class _WideChart extends StatefulWidget {
  const _WideChart({required this.node, required this.height});

  final DshUiChart node;

  final double height;

  @override
  State<_WideChart> createState() => _WideChartState();
}

class _WideChartState extends State<_WideChart> {
  static const _maxSlot = 96.0;

  final _scroll = ScrollController();

  double? _slot;
  bool _pinching = false;
  bool _used = false;

  double _pinchSlot = 0;
  double _pinchSpan = 1;

  double _anchor = 0;

  double _viewport = 0;

  (double, double) _gutters = (0, 0);

  int get _count => widget.node.categories.length;

  double get _fit => math.max(0.0, _viewport - _gutters.$1 - _gutters.$2) / _count;

  double get _initialSlot {
    final node = widget.node;
    final room = switch (node.kind) {
      DshUiChartKind.bar when !node.stacked => math.max(24.0, node.series.length * 8.0 + 12),
      DshUiChartKind.candlestick => 8.0,
      _ => 24.0,
    };
    return math.max(_fit, room);
  }

  double _clampSlot(double slot) => slot.clamp(_fit, math.max(_fit, _maxSlot)).toDouble();

  double _widthAt(double slot) => math.max(_viewport, _gutters.$1 + _gutters.$2 + _count * slot);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scrolled);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _gutters = dshUiChartGutters(context, widget.node);
  }

  @override
  void didUpdateWidget(_WideChart old) {
    super.didUpdateWidget(old);
    if (old.node != widget.node) _gutters = dshUiChartGutters(context, widget.node);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrolled() {
    if (!_used && _scroll.offset > 4) setState(() => _used = true);
  }

  double _local(double globalX) {
    final box = context.findRenderObject()! as RenderBox;
    return box.globalToLocal(Offset(globalX, 0)).dx;
  }

  void _pinchStart(double span, double focal) {
    final slot = _clampSlot(_slot ?? _initialSlot);
    setState(() {
      _pinching = true;
      _used = true;
    });
    _pinchSlot = slot;
    _pinchSpan = math.max(span, 24);
    _anchor = (_scroll.offset + _local(focal) - _gutters.$1) / slot;
  }

  void _pinchUpdate(double span, double focal) {
    final slot = _clampSlot(_pinchSlot * math.max(span, 24) / _pinchSpan);
    final width = _widthAt(slot);
    final offset = (_gutters.$1 + _anchor * slot - _local(focal))
        .clamp(0.0, math.max(0.0, width - _viewport))
        .toDouble();
    _scroll.jumpTo(offset);
    setState(() => _slot = slot);
  }

  void _pinchEnd() => setState(() => _pinching = false);

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DshUiChartHeader(chart: widget.node),
        LayoutBuilder(
          builder: (context, box) {
            _viewport = box.maxWidth;
            final slot = _clampSlot(_slot ?? _initialSlot);
            final width = _widthAt(slot);
            return RawGestureDetector(
              gestures: {
                _PinchRecognizer: GestureRecognizerFactoryWithHandlers<_PinchRecognizer>(
                  _PinchRecognizer.new,
                  (r) => r
                    ..onStart = _pinchStart
                    ..onUpdate = _pinchUpdate
                    ..onEnd = _pinchEnd,
                ),
              },
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  physics: _pinching ? const NeverScrollableScrollPhysics() : null,
                  child: SizedBox(
                    width: width,
                    child: MediaQuery(
                      data: media.copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: double.infinity)),
                      child: DshUiChartView(chart: widget.node, height: widget.height, header: false, pinned: _scroll),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        AnimatedOpacity(
          opacity: _used ? 0 : 1,
          duration: AppMotion.of(context, AppMotion.quick),
          child: Text(
            context.l10n.viewFullChartHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _WideGantt extends StatefulWidget {
  const _WideGantt({required this.node, required this.height});

  final DshUiChart node;
  final double height;

  @override
  State<_WideGantt> createState() => _WideGanttState();
}

class _WideGanttState extends State<_WideGantt> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = dshUiGanttWidth(widget.node, box.maxWidth);
        if (width <= box.maxWidth + 0.5) return DshUiChartView(chart: widget.node, height: widget.height);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DshUiChartHeader(chart: widget.node),
            Scrollbar(
              controller: _scroll,
              child: SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
                  child: DshUiChartView(
                    chart: widget.node,
                    height: widget.height,
                    header: false,
                    pinned: _scroll,
                    viewport: box.maxWidth,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PinchRecognizer extends OneSequenceGestureRecognizer {
  void Function(double span, double focal)? onStart;
  void Function(double span, double focal)? onUpdate;
  VoidCallback? onEnd;

  final _at = <int, Offset>{};

  bool _won = false;

  bool _active = false;

  (int, int)? _pair;

  (int, int) get _firstTwo {
    final [a, b, ...] = _at.keys.toList();
    return (a, b);
  }

  void _report() {
    final pair = _firstTwo;
    if (pair == _pair) {
      onUpdate?.call(_span, _focal);
    } else {
      _pair = pair;
      onStart?.call(_span, _focal);
    }
  }

  double get _span {
    final [a, b, ...] = _at.values.toList();
    return (a.dx - b.dx).abs();
  }

  double get _focal {
    final [a, b, ...] = _at.values.toList();
    return (a.dx + b.dx) / 2;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _at[event.pointer] = event.position;
    if (_won) {
      resolvePointer(event.pointer, GestureDisposition.accepted);
    } else if (_at.length >= 2) {
      _won = true;
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void acceptGesture(int pointer) {
    if (_active || _at.length < 2) return;
    _active = true;
    _pair = null;
    _report();
  }

  @override
  void rejectGesture(int pointer) {
    _at.remove(pointer);
    stopTrackingPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _at[event.pointer] = event.position;
      if (_active && _at.length >= 2) _report();
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _at.remove(event.pointer);
      if (_active && _at.length >= 2 && _firstTwo != _pair) {
        _pair = _firstTwo;
        onStart?.call(_span, _focal);
      } else if (_at.length < 2) {
        _won = false;
        if (_active) {
          _active = false;
          onEnd?.call();
        }
      }
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    if (!_won) resolve(GestureDisposition.rejected);
    _won = false;
    _at.clear();
  }

  @override
  String get debugDescription => 'pinch';
}
