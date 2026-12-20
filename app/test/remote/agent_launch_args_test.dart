import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/remote/agent_launch_args_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('launch arguments preserve quotes and line breaks and retain rejected input', (tester) async {
    final calls = <String?>[];
    const args =
        '--sandbox read-only \\\n'
        r'-c "sqlite_home=\"$HOME/.codex-sqlite-local\""';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: AgentLaunchArgsSheet(
            label: 'Codex',
            request: (value) async {
              calls.add(value);
              if (value == '"') throw const DshRemoteException('bad-request', 'Unclosed quote');
              return value ?? args;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, args);
    await tester.enterText(field, '"');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Unclosed quote'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, '"');
    await tester.enterText(field, '');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(calls, [null, '"', '']);
  });
}
