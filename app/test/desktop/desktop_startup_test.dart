import 'package:dsh_app/desktop/ui/desktop_startup.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/launch/whale_painter.dart';
import 'package:dsh_app/ui/shell/brand_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testTheme;

void main() {
  final whale = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is WhalePainter);

  Widget startup({bool reduced = false}) => MaterialApp(
    theme: testTheme(Brightness.light),
    localizationsDelegates: const [L10n.delegate],
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: const DesktopStartup(),
    ),
  );

  testWidgets('tapping during startup cancels the whale and leaves a static mark', (tester) async {
    await tester.pumpWidget(startup());
    await tester.pump(const Duration(milliseconds: 96));
    expect(whale, findsOneWidget);
    await tester.tap(whale);
    await tester.pump();
    expect(whale, findsNothing);
    expect(find.byType(BrandMark), findsOneWidget);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('reduced motion never starts a whale ticker', (tester) async {
    await tester.pumpWidget(startup(reduced: true));
    await tester.pump();
    expect(whale, findsNothing);
    expect(find.byType(BrandMark), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
