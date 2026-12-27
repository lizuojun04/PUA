import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/ui/engine_settings/field_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'fake_paste.dart';

void main() {
  Future<void> pump(WidgetTester tester, {String? os}) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SecretFieldSheet(
            title: 'Key',
            configured: false,
            writable: true,
            onSave: (_) async {},
            onClear: () async {},
          ),
        ),
        overrides: [if (os != null) operatingSystemProvider.overrideWithValue(os)],
      ),
    );
    await tester.pump();
  }

  Future<void> tapPaste(WidgetTester tester) async {
    await tester.tap(find.byTooltip('粘贴'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  String field(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('Android: Flutter\'s clipboard, without its whitespace', (tester) async {
    final paste = FakePaste(tester, flutterText: ' a b\n');
    await pump(tester, os: 'android');
    await tapPaste(tester);
    expect(field(tester), 'ab');
    expect(paste.reads, isEmpty);
  });

}
