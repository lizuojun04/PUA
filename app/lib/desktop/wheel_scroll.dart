import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

PointerScrollEvent _withDelta(PointerScrollEvent event, Offset delta) => PointerScrollEvent(
  viewId: event.viewId,
  timeStamp: event.timeStamp,
  kind: event.kind,
  device: event.device,
  position: event.position,
  scrollDelta: delta,
  embedderId: event.embedderId,
);

/// Each notch finishes independently. Repeated input adds velocity without
/// restarting an animation or extending a backlog after the wheel stops.
class WheelScroll {
  WheelScroll(this._send);

  final void Function(PointerEvent) _send;
  final _notches = <_Notch>[];
  int? _frame;
  bool _shift = false;

  void handle(PointerEvent event, {required double factor, required int durationMs}) {
    if (event is! PointerScrollEvent || event.kind != PointerDeviceKind.mouse) {
      if (event is PointerDownEvent ||
          event is PointerPanZoomStartEvent ||
          event is PointerRemovedEvent ||
          event is PointerSignalEvent) {
        _cancel();
      }
      _send(event);
      return;
    }

    // High-resolution devices already supply their own intermediate steps.
    final keyboard = HardwareKeyboard.instance;
    final delta = event.scrollDelta;
    if (durationMs == 0 || delta.distance < 40 || keyboard.isControlPressed || keyboard.isMetaPressed) {
      _cancel();
      _send(factor == 1 ? event : _withDelta(event, delta * factor));
      return;
    }
    final last = _notches.lastOrNull?.event;
    if (last != null &&
        (event.viewId != last.viewId ||
            event.device != last.device ||
            keyboard.isShiftPressed != _shift ||
            delta.dx * last.scrollDelta.dx + delta.dy * last.scrollDelta.dy <= 0)) {
      _cancel();
    }
    _shift = keyboard.isShiftPressed;
    _notches.add(_Notch(event, delta * factor, durationMs));
    _frame ??= SchedulerBinding.instance.scheduleFrameCallback(_tick);
  }

  void _cancel() {
    if (_frame != null) SchedulerBinding.instance.cancelFrameCallbackWithId(_frame!);
    _frame = null;
    _notches.clear();
  }

  void _tick(Duration now) {
    _frame = null;
    final keyboard = HardwareKeyboard.instance;
    if (_shift != keyboard.isShiftPressed || keyboard.isControlPressed || keyboard.isMetaPressed) {
      _cancel();
      return;
    }
    // Keep the original hit point when the cursor moves between panels.
    var event = _notches.first.event;
    var delta = Offset.zero;
    for (final notch in _notches) {
      if (notch.event.position != event.position) {
        if (delta != Offset.zero) _send(_withDelta(event, delta));
        event = notch.event;
        delta = Offset.zero;
      }
      delta += notch.advance(now);
    }
    _notches.removeWhere((n) => n.done);
    if (_notches.isNotEmpty) _frame = SchedulerBinding.instance.scheduleFrameCallback(_tick);
    if (delta != Offset.zero) _send(_withDelta(event, delta));
  }
}

class _Notch {
  _Notch(this.event, this.delta, this.durationMs);

  final int durationMs;

  final PointerScrollEvent event;

  final Offset delta;
  Duration? _start;
  double _progress = 0;
  bool get done => _progress == 1;

  Offset advance(Duration now) {
    // Respond on the first frame, then slow to zero over the selected duration.
    _start ??= now - const Duration(milliseconds: 8);
    final t = ((now - _start!).inMicroseconds / ((durationMs + 8) * Duration.microsecondsPerMillisecond)).clamp(
      0.0,
      1.0,
    );
    final before = _progress;
    _progress = t + t * t * (1 - t);
    return delta * (_progress - before);
  }
}
