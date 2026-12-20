import 'package:dsh_app/desktop/wheel_scroll.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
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

  for (final ms in [4, 8, 16, 33]) {
    testWidgets('one notch at ${ms}ms per frame retains distance and stops', (tester) async {
      final steps = <PointerScrollEvent>[];
      final wheel = WheelScroll((event) => steps.add(event as PointerScrollEvent));
      wheel.handle(notch, factor: 1.5, durationMs: 120);
      await tester.pump();
      expect(steps.single.scrollDelta.dy, inExclusiveRange(0, 18));
      for (var t = 0; t < 120; t += ms) {
        await tester.pump(Duration(milliseconds: ms));
      }
      expect(steps.length, 1 + (120 / ms).ceil());
      final total = steps.fold(Offset.zero, (offset, event) => offset + event.scrollDelta);
      expect(total.dx, closeTo(-3, 0.001));
      expect(total.dy, closeTo(180, 0.001));
      for (final step in steps) {
        expect(step.viewId, notch.viewId);
        expect(step.embedderId, notch.embedderId);
        expect(step.position, notch.position);
        expect(step.device, notch.device);
        expect(step.scrollDelta.dy, greaterThan(0));
      }
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  testWidgets('180 ms tracks a simulated 120 Hz display and preserves wheel distance', (tester) async {
    final offsets = <double>[];
    final wheel = WheelScroll((e) => offsets.add((e as PointerScrollEvent).scrollDelta.dy));
    wheel.handle(notch, factor: 1.5, durationMs: 180);
    await tester.pump();
    for (var frame = 1; frame <= 22; frame++) {
      await tester.pump(const Duration(microseconds: 8333));
      expect(offsets.length, frame + 1);
    }
    expect(offsets.reduce((a, b) => a + b), closeTo(180, .001));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('rapid input coalesces and a reversal or a click cancels residual motion', (tester) async {
    final events = <PointerEvent>[];
    final wheel = WheelScroll(events.add);
    for (var i = 0; i < 4; i++) {
      wheel.handle(notch, factor: 2, durationMs: 120);
    }
    await tester.pump();
    expect(events, hasLength(1));
    wheel.handle(
      const PointerScrollEvent(viewId: 5, device: 7, scrollDelta: Offset(0, -120)),
      factor: 2,
      durationMs: 120,
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect((events.last as PointerScrollEvent).scrollDelta.dy, lessThan(0));
    wheel.handle(const PointerDownEvent(), factor: 2, durationMs: 120);
    await tester.pump(const Duration(milliseconds: 16));
    expect(events.last, isA<PointerDownEvent>());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('trackpad, reduced motion, fine wheel and Ctrl+wheel do not start animations', (tester) async {
    final events = <PointerEvent>[];
    final wheel = WheelScroll(events.add);
    const pan = PointerPanZoomUpdateEvent(panDelta: Offset(0, 2));
    const pad = PointerScrollEvent(kind: PointerDeviceKind.trackpad, scrollDelta: Offset(0, 120));
    const fine = PointerScrollEvent(scrollDelta: Offset(0, 2));
    for (final event in [pan, pad, fine]) {
      wheel.handle(event, factor: 1, durationMs: 120);
      expect(events.last, same(event));
    }
    wheel.handle(notch, factor: 2, durationMs: 0);
    expect((events.last as PointerScrollEvent).scrollDelta.dy, 240);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    wheel.handle(notch, factor: 1, durationMs: 120);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(events.last, same(notch));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('actual scrollables on either side receive only their own distance', (tester) async {
    final left = ScrollController(), right = ScrollController(initialScrollOffset: 500);
    addTearDown(left.dispose);
    addTearDown(right.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: [
            for (final controller in [left, right])
              Expanded(
                child: ListView.builder(
                  controller: controller,
                  reverse: controller == right,
                  itemCount: 50,
                  itemExtent: 80,
                  itemBuilder: (_, i) => Text('row $i'),
                ),
              ),
          ],
        ),
      ),
    );
    final wheel = WheelScroll(tester.binding.handlePointerEvent);
    for (final x in [200.0, 200.0, 600.0]) {
      wheel.handle(
        PointerScrollEvent(position: Offset(x, 200), scrollDelta: const Offset(0, 100)),
        factor: 2,
        durationMs: 120,
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(left.offset, inExclusiveRange(0, 400));
    expect(right.offset, inExclusiveRange(300, 500));
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    expect(left.offset, closeTo(400, 0.001));
    expect(right.offset, closeTo(300, 0.001));
  });
}
