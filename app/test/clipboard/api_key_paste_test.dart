
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/onboarding/api_key_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart';
import 'fake_paste.dart';

void main() {
  Future<void> pump(WidgetTester tester, {String? os}) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const ApiKeyPage(onboarding: false),
        brightness: Brightness.light,
        overrides: [
          if (os != null) operatingSystemProvider.overrideWithValue(os),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
        ],
      ),
    );
    await tester.pump();
  }

  Future<void> tapPaste(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, '粘贴'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  TextEditingValue value(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller!.value;

  testWidgets('Android: Flutter\'s clipboard, spaces gone, cursor at the end', (tester) async {
    final paste = FakePaste(tester, flutterText: ' sk-a b\n');
    await pump(tester, os: 'android');
    await tapPaste(tester);
    expect(value(tester).text, 'sk-ab');
    expect(value(tester).selection, const TextSelection.collapsed(offset: 5));
    expect(paste.flutterReads, 1);
    expect(paste.reads, isEmpty);
  });

  testWidgets('Android: nothing on the clipboard, nothing happens', (tester) async {
    final paste = FakePaste(tester);
    await pump(tester, os: 'android');
    await tapPaste(tester);
    expect(value(tester).text, isEmpty);
    expect(paste.flutterReads, 1);
    expect(find.byType(SnackBar), findsNothing);
  });

}
