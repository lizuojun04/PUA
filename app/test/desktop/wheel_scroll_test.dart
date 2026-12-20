import 'package:dsh_app/desktop/wheel_scroll.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const notch = PointerScrollEvent(
    viewId: 5,
    embedderId: 99,
    device: 7,
    position: Offset(16, 20),
    timeStamp: Duration(milliseconds: 2),
    scrollDelta: Offset(-2, 120),
  );

  test('one input gives one immediate delta on the original view, including a reversal', () {
    expect(scaleWheel(notch, 1), same(notch));
    final result = scaleWheel(notch, 1.5) as PointerScrollEvent;
    expect(result.scrollDelta, const Offset(-3, 180));
    expect(result.viewId, notch.viewId);
    expect(result.embedderId, notch.embedderId);
    expect(result.position, notch.position);
    expect(result.timeStamp, notch.timeStamp);
    expect(result.device, notch.device);
    const reverse = PointerScrollEvent(scrollDelta: Offset(0, -1));
    expect((scaleWheel(reverse, 2) as PointerScrollEvent).scrollDelta.dy, -2);
  });

  test('trackpad and non-scroll events are unchanged', () {
    const pan = PointerPanZoomUpdateEvent(panDelta: Offset(0, 2));
    const pad = PointerScrollEvent(kind: PointerDeviceKind.trackpad, scrollDelta: Offset(0, 32));
    expect(scaleWheel(pan, 3), same(pan));
    expect(scaleWheel(pad, 3), same(pad));
  });
}
