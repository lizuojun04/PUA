import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class RightClickAsLongPress extends StatefulWidget {
  const RightClickAsLongPress({super.key, required this.child});

  final Widget child;

  @override
  State<RightClickAsLongPress> createState() => _RightClickAsLongPressState();
}

class _RightClickAsLongPressState extends State<RightClickAsLongPress> {
  int? _pointer;
  Offset _at = Offset.zero;

  void _down(PointerDownEvent event) {
    _pointer = event.kind == PointerDeviceKind.mouse && event.buttons == kSecondaryMouseButton ? event.pointer : null;
    _at = event.position;
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if ((event.position - _at).distance > kTouchSlop) return;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, event.position, View.of(context).viewId);
    longPressAt(result)?.call();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _down,
    onPointerUp: _up,
    onPointerCancel: (_) => _pointer = null,
    child: widget.child,
  );
}

@visibleForTesting
VoidCallback? longPressAt(HitTestResult result) {
  for (final entry in result.path) {
    final target = entry.target;
    if (target is RenderEditable || target is RenderTakesRightClick) return null;
    if (target is RenderSemanticsGestureHandler && target.onLongPress != null) return target.onLongPress;
    if (target is RenderSemanticsAnnotations && target.properties.onLongPress != null) {
      return target.properties.onLongPress;
    }
  }
  return null;
}

class TakesRightClick extends SingleChildRenderObjectWidget {
  const TakesRightClick({super.key, super.child});

  @override
  RenderTakesRightClick createRenderObject(BuildContext context) => RenderTakesRightClick();
}

class RenderTakesRightClick extends RenderProxyBox {}
