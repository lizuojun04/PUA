import 'package:flutter/gestures.dart';

PointerEvent scaleWheel(PointerEvent event, double factor) {
  if (factor == 1 || event is! PointerScrollEvent || event.kind != PointerDeviceKind.mouse) return event;
  return PointerScrollEvent(
    viewId: event.viewId,
    timeStamp: event.timeStamp,
    kind: event.kind,
    device: event.device,
    position: event.position,
    scrollDelta: event.scrollDelta * factor,
    embedderId: event.embedderId,
  );
}
