import 'package:dsh_app/desktop/ui/desktop_notices.dart';
import 'package:dsh_app/desktop/ui/desktop_title_bar.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/common/brief_notice.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

Future<ScaffoldMessengerState> mount(WidgetTester tester, double width) async {
  useDesktop(tester, Size(width, 800));
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: AppLocale.supported,
        builder: (_, child) => DesktopNotices(child: child!),
        home: const Scaffold(body: Text('body')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ScaffoldMessenger.of(tester.element(find.text('body')));
}

void main() {
  const bubble = ValueKey('desktop-notice');
  testWidgets('Saved uses the free area of the title bar and can be dismissed', (tester) async {
    final messenger = await mount(tester, 1390);
    messenger.showBriefNotice('Saved');
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    final box = tester.getRect(find.byKey(bubble));
    expect(box.left, greaterThan(284));
    expect(box.right, lessThan((1390 - DesktopTitleBar.searchWidth(1390)) / 2));
    expect(box.bottom, lessThanOrEqualTo(DesktopTitleBar.height));
    expect((tester.widget<Material>(find.byKey(bubble)).color!).computeLuminance(), lessThan(.5));
    await tester.tap(find.byIcon(AppIcons.close));
    await tester.pump();
    expect(find.text('Saved'), findsNothing);
    messenger.showBriefNotice('First');
    messenger.showBriefNotice('Second');
    await tester.pump();
    expect(find.text('Second'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(bubble), findsNothing);
  });

  testWidgets('narrow window keeps search accessible and undo keeps its callback and receipt', (tester) async {
    final messenger = await mount(tester, 650);
    var undo = false;
    final action = messenger.showUndoNotice(
      'Moved to archive',
      undoLabel: 'Undo',
      onUndo: () => undo = true,
      window: const Duration(seconds: 5),
    );
    final second = messenger.showSnackBar(const SnackBar(content: Text('next')));
    await tester.pump();
    expect(tester.getRect(find.byKey(bubble)).top, greaterThan(DesktopTitleBar.height));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(undo, isTrue);
    expect(await action.closed, SnackBarClosedReason.action);
    expect(find.text('next'), findsOneWidget);
    second.close();
    await tester.pump();
    expect(await second.closed, SnackBarClosedReason.hide);
  });
}
