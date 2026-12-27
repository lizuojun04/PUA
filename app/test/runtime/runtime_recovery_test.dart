import 'dart:async';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/ui/engine/local_uninstall.dart';

class _Bridge extends RuntimeBridge {
  _Bridge(MethodChannel methods) : super(methods: methods);
  @override
  Stream<RuntimeEvent> get events => const Stream.empty();
  @override
  Future<RuntimeStatus> status() async => const RuntimeStatus(phase: RuntimePhase.notInstalled);
  @override
  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) async => const RuntimeLogSnapshot([], 0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/runtime-recovery');
  final calls = <MethodCall>[];
  var resetCode = 'reset_failed';
  late ProviderContainer container;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    resetCode = 'reset_failed';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'reset' && resetCode.isNotEmpty) throw PlatformException(code: resetCode);
      return null;
    });
    container = ProviderContainer(overrides: [runtimeBridgeProvider.overrideWithValue(_Bridge(channel))]);
    container.read(localRuntimeProvider);
  });
  tearDown(() {
    container.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('Android reset forwards only the requested keep options', () async {
    resetCode = '';
    await container.read(localRuntimeProvider.notifier).resetKeeping(ResetKeep.suggested);
    expect(calls.single.arguments, {'keep': ['uiAndSkills']});
  });
  test('actual uninstall still rolls back a request rejected before commit', () async {
    resetCode = 'reset_failed';
    container.read(onboardingPrefsProvider);
    await Future<void>.delayed(Duration.zero);
    await expectLater(LocalUninstall.run(container), throwsA(isA<PlatformException>().having((error) => error.code, 'code', resetCode)));
    expect(container.read(onboardingPrefsProvider).localDeclined, isFalse);
    expect((await SharedPreferences.getInstance()).getBool('onboarding_local_declined'), isFalse);
    expect(calls.map((call) => call.method), ['reset']);
  });

  test('overlapping uninstall calls share one native transaction and release the slot after failure', () async {
    container.read(onboardingPrefsProvider);
    await Future<void>.delayed(Duration.zero);
    final firstReset = Completer<void>();
    final release = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'reset') {
        if (!firstReset.isCompleted) firstReset.complete();
        await release.future;
        throw PlatformException(code: resetCode);
      }
      return null;
    });
    resetCode = 'reset_failed';
    final first = LocalUninstall.run(container);
    final firstResult = expectLater(first, throwsA(isA<PlatformException>()));
    await firstReset.future;
    final second = LocalUninstall.run(container);
    final secondResult = expectLater(second, throwsA(isA<PlatformException>()));
    await Future<void>.delayed(Duration.zero);
    final resetCountWhilePending = calls.where((call) => call.method == 'reset').length;
    release.complete();
    await Future.wait([firstResult, secondResult]);
    expect(resetCountWhilePending, 1);
    expect(identical(first, second), isTrue);
    expect(container.read(onboardingPrefsProvider).localDeclined, isFalse);
    resetCode = 'reset_failed';
    await expectLater(LocalUninstall.run(container), throwsA(isA<PlatformException>().having((error) => error.code, 'code', resetCode)));
    expect(calls.where((call) => call.method == 'reset'), hasLength(2));
    expect(container.read(onboardingPrefsProvider).localDeclined, isFalse);
  });

  test('different containers have separate transactions and disposing one does not retain its slot', () async {
    container.read(onboardingPrefsProvider);
    final other = ProviderContainer(overrides: [runtimeBridgeProvider.overrideWithValue(_Bridge(channel))]);
    other.read(localRuntimeProvider);
    other.read(onboardingPrefsProvider);
    await Future<void>.delayed(Duration.zero);
    final bothReset = Completer<void>();
    final release = Completer<void>();
    var resetCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reset') {
        if (++resetCount == 2) bothReset.complete();
        await release.future;
        throw PlatformException(code: 'reset_failed');
      }
      return null;
    });
    final first = LocalUninstall.run(container);
    final second = LocalUninstall.run(other);
    final results = [expectLater(first, throwsA(isA<PlatformException>())),
        expectLater(second, throwsA(isA<PlatformException>()))];
    await bothReset.future;
    expect(identical(first, second), isFalse);
    other.dispose();
    release.complete();
    await Future.wait(results);
    await expectLater(LocalUninstall.run(other), throwsStateError);
    expect(resetCount, 2);
    expect(container.read(onboardingPrefsProvider).localDeclined, isFalse);
  });

  test('synchronous preference listeners cannot reenter before the uninstall slot is registered', () async {
    container.read(onboardingPrefsProvider);
    await Future<void>.delayed(Duration.zero);
    resetCode = 'reset_failed';
    Future<void>? reentered;
    Future<void>? reenteredResult;
    var entered = false;
    final subscription = container.listen(onboardingPrefsProvider, (previous, next) {
      if (!entered && next.localDeclined) {
        entered = true;
        reentered = LocalUninstall.run(container);
        reenteredResult = expectLater(reentered, throwsA(isA<PlatformException>()));
      }
    });
    final first = LocalUninstall.run(container);
    await expectLater(first, throwsA(isA<PlatformException>()));
    await reenteredResult;
    subscription.close();
    expect(entered, isTrue);
    expect(calls.where((call) => call.method == 'reset'), hasLength(1));
    expect(identical(first, reentered), isTrue);
    expect(container.read(onboardingPrefsProvider).localDeclined, isFalse);
  });

}
