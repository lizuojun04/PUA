
import 'package:dsh_app/ui/common/field_paste.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'fake_paste.dart';

class _Field extends StatefulWidget {
  const _Field({this.inSheet = false});

  final bool inSheet;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> with FieldPaste<_Field> {
  String? got;
  String? said;

  Future<String?> read() => readClipboard();

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () async {
      final text = await readClipboard(say: widget.inSheet ? (message) => setState(() => said = message) : null);
      if (mounted) setState(() => got = text);
    },
    child: const Text('paste'),
  );
}

void main() {
  Future<_FieldState> pump(WidgetTester tester, {String? os, bool inSheet = false}) async {
    await tester.pumpWidget(
      testApp(
        Scaffold(body: _Field(inSheet: inSheet)),
        overrides: [if (os != null) operatingSystemProvider.overrideWithValue(os)],
      ),
    );
    return tester.state<_FieldState>(find.byType(_Field));
  }

  Future<void> tap(WidgetTester tester) async {
    await tester.tap(find.text('paste'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('Android: Flutter\'s clipboard, as it is, and never the native window', (tester) async {
    final paste = FakePaste(tester, flutterText: '  raw\n');
    final field = await pump(tester, os: 'android');
    await tap(tester);
    expect(field.got, '  raw\n');
    expect(paste.flutterReads, 1);
    expect(paste.reads, isEmpty);
  });

  testWidgets('Android: a clipboard that throws still throws, for the field to meet', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' ? throw PlatformException(code: 'x') : null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pump(tester, os: 'android');
    final field = tester.state<_FieldState>(find.byType(_Field));
    await expectLater(field.read(), throwsA(isA<PlatformException>()));
  });
}
