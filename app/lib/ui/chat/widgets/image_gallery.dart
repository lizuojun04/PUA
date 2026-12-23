import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';

@immutable
class ViewerImage {
  const ViewerImage({required this.name, required ImageProvider this.image, this.heroTag}) : load = null;

  const ViewerImage.lazy({required this.name, required Future<ImageProvider> Function() this.load, this.heroTag})
    : image = null;

  final String name;
  final ImageProvider? image;
  final Future<ImageProvider> Function()? load;
  final Object? heroTag;
}

class ImagePager extends StatefulWidget {
  const ImagePager({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.initialPage = 0,
    this.onPageChanged,
    this.onTap,
    this.onLongPress,
    this.tapWhenZoomed = false,
  }) : assert(itemCount > 0);

  final int itemCount;
  final int initialPage;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int>? onPageChanged;
  final VoidCallback? onTap;
  final ValueChanged<int>? onLongPress;
  final bool tapWhenZoomed;

  @override
  State<ImagePager> createState() => _ImagePagerState();
}

class _ImagePagerState extends State<ImagePager> {
  late int _index = widget.initialPage.clamp(0, widget.itemCount - 1);
  late final _pages = PageController(initialPage: _index);
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _pages,
    physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
    itemCount: widget.itemCount,
    onPageChanged: (index) {
      Feel.tick();
      setState(() {
        _index = index;
        _zoomed = false;
      });
      widget.onPageChanged?.call(index);
    },
    itemBuilder: (context, index) => ZoomableImage(
      key: ValueKey((index, index == _index)),
      onTap: widget.onTap,
      tapWhenZoomed: widget.tapWhenZoomed,
      onLongPress: widget.onLongPress == null ? null : () => widget.onLongPress!(index),
      onZoomChanged: (zoomed) {
        if (index == _index && zoomed != _zoomed) setState(() => _zoomed = zoomed);
      },
      child: widget.itemBuilder(context, index),
    ),
  );
}

class ZoomableImage extends StatefulWidget {
  const ZoomableImage({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onZoomChanged,
    this.controls = false,
    this.tapWhenZoomed = false,
  });

  static const maxScale = 8.0;
  static const doubleTapScale = 2.5;

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onZoomChanged;
  final bool controls;
  final bool tapWhenZoomed;

  @override
  State<ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<ZoomableImage> {
  double _scale = 1;
  Offset _offset = Offset.zero;
  double _startScale = 1;
  Offset _sceneFocalPoint = Offset.zero;
  Offset _doubleTap = Offset.zero;
  Size _size = Size.zero;

  bool get _zoomed => _scale > 1.01;

  double get _minimum => widget.controls ? 0.25 : 1;

  Offset _bounded(Offset offset, double scale) => scale < 1
      ? _size.center(Offset.zero) * (1 - scale)
      : Offset(offset.dx.clamp(-_size.width * (scale - 1), 0.0), offset.dy.clamp(-_size.height * (scale - 1), 0.0));

  void _setTransform(double scale, Offset offset) {
    final wasZoomed = _zoomed;
    setState(() {
      _scale = scale;
      _offset = _bounded(offset, scale);
    });
    if (_zoomed != wasZoomed) widget.onZoomChanged?.call(_zoomed);
  }

  void _start(ScaleStartDetails details) {
    _startScale = _scale;
    _sceneFocalPoint = (details.localFocalPoint - _offset) / _scale;
  }

  void _update(ScaleUpdateDetails details) {
    final scale = (_startScale * details.scale).clamp(_minimum, ZoomableImage.maxScale);
    _setTransform(scale, details.localFocalPoint - _sceneFocalPoint * scale);
  }

  void _toggleZoom() {
    final scale = _zoomed ? 1.0 : ZoomableImage.doubleTapScale;
    _setTransform(scale, _zoomed ? Offset.zero : _doubleTap * (1 - scale));
  }

  void _zoom(double value, [Offset? center]) {
    final scale = value.clamp(_minimum, ZoomableImage.maxScale);
    final point = center ?? _size.center(Offset.zero);
    _setTransform(scale, point - (point - _offset) * (scale / _scale));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.controls) return _viewer();
    final l = context.l10n;
    return Column(
      children: [
        Expanded(
          child: Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
              GestureBinding.instance.pointerSignalResolver.register(event, (_) {
                _zoom(_scale * (event.scrollDelta.dy < 0 ? 1.25 : .8), event.localPosition);
              });
            },
            child: _viewer(),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: l.workspacePdfZoomOut,
                icon: const Icon(AppIcons.decrement, size: 18),
                onPressed: _scale > _minimum ? () => _zoom(_scale - .25) : null,
              ),
              Tooltip(
                message: l.launchFit,
                child: TextButton(onPressed: () => _zoom(1), child: Text('${(_scale * 100).round()}%')),
              ),
              IconButton(
                tooltip: l.workspacePdfZoomIn,
                icon: const Icon(AppIcons.increment, size: 18),
                onPressed: _scale < ZoomableImage.maxScale ? () => _zoom(_scale + .25) : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _viewer() => LayoutBuilder(
    builder: (context, constraints) {
      _size = constraints.biggest;
      _offset = _bounded(_offset, _scale);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _zoomed && !widget.tapWhenZoomed ? null : widget.onTap,
        onLongPress: widget.onLongPress,
        onDoubleTapDown: (details) => _doubleTap = details.localPosition,
        onDoubleTap: _toggleZoom,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            _ImageScaleGestureRecognizer: GestureRecognizerFactoryWithHandlers<_ImageScaleGestureRecognizer>(
              () => _ImageScaleGestureRecognizer(debugOwner: this),
              (recognizer) {
                recognizer
                  ..canPan = (() => _zoomed)
                  ..onStart = _start
                  ..onUpdate = _update;
              },
            ),
          },
          child: ClipRect(
            child: Transform(
              alignment: Alignment.topLeft,
              transform: Matrix4.identity()
                ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
                ..scaleByDouble(_scale, _scale, 1, 1),
              child: SizedBox.expand(child: widget.child),
            ),
          ),
        ),
      );
    },
  );
}

class _ImageScaleGestureRecognizer extends ScaleGestureRecognizer {
  _ImageScaleGestureRecognizer({super.debugOwner});

  bool Function() canPan = () => false;

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.accepted && pointerCount < 2 && !canPan()) return;
    super.resolve(disposition);
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerDownEvent && pointerCount > 1) resolve(GestureDisposition.accepted);
  }
}
