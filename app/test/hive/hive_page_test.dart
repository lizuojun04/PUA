import 'package:dsh_app/state/host_projection.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hive_sample.dart';

void main() {
  test('Hive replaces the Host projection without making client-owned peer subscriptions', () {
    var includeRemote = true;
    final c = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWithBuild((_, _) => HostRef.local),
        settingsProvider.overrideWithBuild((_, _) => const AppSettings(loaded: true)),
        hostProjectionProvider.overrideWith(
          (ref) => AsyncData(
            AgentHostUpdate({
              'hostId': 'own',
              'devices': [
                {'id': 'own', 'name': 'home'},
                if (includeRemote) {'id': 'peer', 'name': 'work'},
              ],
            }),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    final subscription = c.listen(hiveSourcesProvider, (_, _) {});
    expect(subscription.read().map((d) => d.view.id), ['own', 'peer']);
    includeRemote = false;
    c.invalidate(hostProjectionProvider);
    expect(subscription.read().single.view.id, 'own');
  });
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
