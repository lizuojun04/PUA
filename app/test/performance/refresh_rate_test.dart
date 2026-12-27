import 'dart:async';

import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/performance/refresh_rate.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/common/streaming_cursor.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RefreshRateService.instance.resetForTest();
  });

  tearDown(() {
    RefreshRateService.instance.resetForTest();
  });

  Future<void> waitLoaded(ProviderContainer container) async {
    final notifier = container.read(performancePrefsProvider.notifier);
    await notifier.ready;
    for (var i = 0; i < 40; i++) {
      if (container.read(performancePrefsProvider).loaded) return;
      await Future<void>.delayed(Duration.zero);
    }
    fail('preferences did not finish loading');
  }

  test('the stored choice loads and saves', () async {
    SharedPreferences.setMockInitialValues({'performance.refresh_rate': 'system'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await waitLoaded(container);
    expect(container.read(performancePrefsProvider).refreshRate, RefreshRateMode.system);
    await container.read(performancePrefsProvider.notifier).setRefreshRate(RefreshRateMode.max);
    expect(container.read(performancePrefsProvider).refreshRate, RefreshRateMode.max);
    expect((await SharedPreferences.getInstance()).getString('performance.refresh_rate'), 'max');
  });

  test('the default is auto, and old installs read as auto', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await waitLoaded(container);
    expect(container.read(performancePrefsProvider).refreshRate, RefreshRateMode.auto);
  });

  test('mode changes reach the platform once', () async {
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(RefreshRateService.channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(RefreshRateService.channel, null));

    final service = RefreshRateService.instance;
    service.start();
    await service.setMode(RefreshRateMode.max);
    await service.setMode(RefreshRateMode.max);
    await Future<void>.delayed(Duration.zero);

    final modes = calls
        .where((call) => call.method == 'setRefreshRateMode')
        .map((call) => (call.arguments as Map<Object?, Object?>)['mode'])
        .toList();
    expect(modes, ['auto', 'max']);
  });

  List<String> record() {
    final calls = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(RefreshRateService.channel, (call) async {
      calls.add('${call.method} ${(call.arguments as Map<Object?, Object?>).values.single}');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(RefreshRateService.channel, null));
    return calls;
  }

  Duration frames(int count, Duration gap, {Duration from = Duration.zero}) {
    var at = from;
    for (var i = 0; i < count; i++) {
      at += gap;
      RefreshRateService.instance.frameForTest(at);
    }
    return at;
  }

  const cadence = Duration(milliseconds: 8);
  const blink = Duration(milliseconds: 500);

  group('on Android', () {

    const petIdle = Duration(milliseconds: 50);

    testWidgets('a blinking cursor and a 20 fps idle pet never pin 120 Hz', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = Duration.zero;
      for (var i = 0; i < 10; i++) {
        at = frames(1, blink, from: at);
        await tester.pump(blink);
      }
      for (var i = 0; i < 40; i++) {
        at = frames(1, petIdle, from: at);
        await tester.pump(petIdle);
      }
      expect(calls, ['setRefreshRateMode auto']);
    });

    testWidgets('motion cadence activates within a few frames and releases even while a cursor blinks or pet idles', (
      tester,
    ) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = frames(1, blink);
      at = frames(RefreshRateService.motionFrames - 1, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);
      at = frames(1, cadence, from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      for (var i = 0; i < 16; i++) {
        await tester.pump(petIdle);
        at = frames(1, petIdle, from: at);
      }
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true', 'setFrameActive false']);
      at = frames(RefreshRateService.motionFrames + 1, const Duration(milliseconds: 34), from: at + blink);
      await tester.pump();
      expect(calls.last, 'setFrameActive true');
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
    });

    testWidgets('24 Hz and 30 Hz LTPO non-touch animations boost within 2 motion gaps', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var at = frames(1, blink);
      at = frames(1, const Duration(milliseconds: 42), from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);
      at = frames(1, const Duration(milliseconds: 42), from: at);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');

      calls.clear();
      at = frames(1, blink, from: at);
      at = frames(2, const Duration(milliseconds: 34), from: at);
      await tester.pump();
      expect(calls, ['setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls, ['setFrameActive true', 'setFrameActive false']);
    });

    testWidgets('long motion says active once, with no renewals and no timer per frame', (tester) async {
      final calls = record();
      RefreshRateService.instance.start();
      var timers = 0;
      final counted = Zone.current.fork(
        specification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            timers++;
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      var at = Duration.zero;
      for (var i = 0; i < 1000; i++) {
        await tester.pump(cadence);
        at += cadence;
        counted.run(() => RefreshRateService.instance.frameForTest(at));
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
      expect(timers, lessThan(20));
    });

    testWidgets('modes pass through and frames do nothing outside auto', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance;
      service.start();
      await service.setMode(RefreshRateMode.max);
      frames(10, cadence);
      await service.setMode(RefreshRateMode.system);
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setRefreshRateMode max', 'setRefreshRateMode system']);
    });

    testWidgets('passive-only tickers and passive wallpaper frames never activate 120 Hz', (tester) async {
      final calls = record();
      final service = RefreshRateService.instance..start();
      final handle = PassiveMotionHandle()..setActive(true);
      addTearDown(handle.dispose);
      expect(service.passiveTickerCount, 1);

      var at = Duration.zero;
      for (var i = 0; i < 12; i++) {
        at += cadence;
        service.frameForTest(at, activeTickers: 1, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);

      handle.setActive(false);
      for (var i = 0; i < 12; i++) {
        at += const Duration(milliseconds: 33);
        service.markPassiveFrame();
        service.frameForTest(at, activeTickers: 0, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);

      handle.setActive(true);
      for (var i = 0; i < RefreshRateService.motionFrames + 1; i++) {
        at += cadence;
        service.frameForTest(at, activeTickers: 2, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto', 'setFrameActive true']);
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');

      at += blink;
      for (var i = 0; i < RefreshRateService.motionFrames + 1; i++) {
        at += cadence;
        service.frameForTest(at, activeTickers: 1, pointerMoved: true);
      }
      await tester.pump();
      expect(calls.last, 'setFrameActive true');
      await tester.pump(RefreshRateService.idleAfter);
      expect(calls.last, 'setFrameActive false');
    });

    testWidgets('StreamingCursor and StatusDot(busy) register passive handles gated by TickerMode', (tester) async {
      final service = RefreshRateService.instance;
      Widget tree({required bool tickerEnabled}) => MaterialApp(
        theme: buildLightTheme(),
        home: TickerMode(
          enabled: tickerEnabled,
          child: const Row(
            children: [
              StreamingCursor(),
              StatusDot(tone: StatusTone.busy),
            ],
          ),
        ),
      );
      await tester.pumpWidget(tree(tickerEnabled: true));
      expect(service.passiveTickerCount, 2);

      await tester.pumpWidget(tree(tickerEnabled: false));
      expect(service.passiveTickerCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(service.passiveTickerCount, 0);
    });
  });

  group('frame cache', () {
    (ProviderContainer, List<bool>) app(String os) {
      final sent = <bool>[];
      final container = ProviderContainer(
        overrides: [
          operatingSystemProvider.overrideWithValue(os),
          performanceChannelProvider.overrideWithValue(_RecordingChannel(sent)),
        ],
      );
      addTearDown(container.dispose);
      return (container, sent);
    }

    test('on Android nothing reaches the channel and diagnostics keep their shape', () async {
      SharedPreferences.setMockInitialValues({'performance.frame_cache': false});
      final holder = Provider<Map<String, Object?>>(performanceDiagnostics);
      final (container, sent) = app('android');
      await waitLoaded(container);
      await container.read(performancePrefsProvider.notifier).setFrameCache(true);
      expect(sent, isEmpty);
      expect(container.read(holder)['preferences'], isNot(contains('frameCache')));
    });
  });
}

class _RecordingChannel extends PerformanceChannel {
  _RecordingChannel(this.sent);
  final List<bool> sent;

  @override
  Future<PerformanceSnapshot> snapshot() async => const PerformanceSnapshot(loaded: true);
  @override
  Stream<PerformanceSnapshot> get changes => const Stream.empty();
  @override
  Future<void> setFrameCache(bool enabled) async => sent.add(enabled);
}
