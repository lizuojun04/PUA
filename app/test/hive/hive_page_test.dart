import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hive_sample.dart';

void main() {
  test('counts devices once and separates active agents from approvals', () {
    final m = HiveModel.of([...hiveSample(), ...hiveSample()]);
    expect((m.devices.length, m.cells.length, m.busy, m.waiting), (2, 2, 1, 1));
  });
  testWidgets('Hive shows status on desktop and phone', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [const Size(1280, 800), const Size(370, 800)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [hiveSourcesProvider.overrideWith((ref) => hiveSample())],
          child: const MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: HivePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final name in ['Codex', 'DSH', 'Working', 'Waits for you']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
  });
}
