import 'dart:async';

import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/ui/remote/pairing_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../chat/support/harness.dart';

const _code = 'https://dsh.r2049.cn/pair#v1.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

class _NoCamera extends MobileScannerPlatform {
  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) => Completer<MobileScannerViewAttributes>().future;
  @override
  Widget buildCameraView() => const SizedBox();
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const appChannel = MethodChannel('dsh/app');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> reported;
  late List<String> calls;
  late Future<Object?> Function() answer;

  Widget app(String os) => testApp(
    Scaffold(body: Consumer(builder: (context, ref, _) => ref.watch(pairingScannerProvider)(context, reported.add))),
    overrides: [operatingSystemProvider.overrideWithValue(os)],
  );

  setUp(() {
    reported = [];
    calls = [];
    answer = () async => _code;
    messenger.setMockMethodCallHandler(appChannel, (call) {
      calls.add(call.method);
      return answer();
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(appChannel, null));

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  }


  testWidgets('Android keeps the camera box with 从相册识别 and never asks for the system scan page', (tester) async {
    final original = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = _NoCamera();
    addTearDown(() => MobileScannerPlatform.instance = original);
    answer = () => Completer<Object?>().future;
    await tester.pumpWidget(app('android'));
    await tester.pump();
    expect(find.text('从相册识别'), findsOneWidget);
    expect(find.text('扫码'), findsNothing);
    expect(calls, ['initializePairingScanner']);
    await leave(tester);
  });
}
