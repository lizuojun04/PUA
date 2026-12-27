
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/ui_mode_state.dart';
import 'package:dsh_app/ui/web/web_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

Future<ProviderContainer> pumpEntry(WidgetTester tester, String os) async {
  SharedPreferences.setMockInitialValues({});
  usePhoneView(tester);
  for (final name in ['dsh/shortcuts', 'dsh/share']) {
    final channel = MethodChannel(name);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => true);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  }
  await tester.pumpWidget(
    testApp(
      const Scaffold(body: WebEntryHost()),
      overrides: [...ChatHarness().overrides, operatingSystemProvider.overrideWithValue(os)],
    ),
  );
  await pumpFrames(tester);
  return ProviderScope.containerOf(tester.element(find.byType(WebEntryHost)));
}

Future<void> sendEntry(WidgetTester tester, Map<String, Object?> entry) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'dsh/shortcuts',
    const StandardMethodCodec().encodeMethodCall(MethodCall('entry', entry)),
    (_) {},
  );
  await pumpFrames(tester);
}

Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {

  testWidgets('Android retains its existing new-chat payload contract', (tester) async {
    final container = await pumpEntry(tester, 'android');
    await sendEntry(tester, {'kind': 'new', 'text': 'ordinary text'});
    final request = container.read(webOpenProvider);
    final observed = (request?.target.newSession, request?.compose);
    await unmount(tester);
    expect(observed, (true, null));
  });
}
