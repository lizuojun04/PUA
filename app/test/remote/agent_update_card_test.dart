import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_install_state.dart';
import 'package:dsh_app/ui/remote/agent_update_card.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const backend = AgentBackendInfo(id: 'codex', label: 'Codex', acp: false, installed: true, version: '1.0.0');

  for (final width in [360.0, 1120.0]) {
    testWidgets('maintenance on a ${width.toInt()}px screen follows the selected Host', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> show(AgentUpdateInfo info) async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              agentUpdatesProvider.overrideWith((ref) => Stream.value({'codex': info})),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              locale: const Locale('en'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: ListView(children: const [AgentUpdateCard(backend: backend)]),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      const update = ValueKey('agent-update-runtime');
      await show(
        const AgentUpdateInfo(
          backend: 'codex',
          source: 'managed',
          current: '1.0.0',
          latest: '1.1.0',
          available: true,
          canUpdate: true,
        ),
      );
      expect(find.text('Managed by PUA'), findsOneWidget);
      expect(find.byKey(update), findsOneWidget);
      expect(find.text('1.1.0'), findsOneWidget);
      await show(
        const AgentUpdateInfo(backend: 'codex', source: 'external', current: '1.0.0', latest: '1.1.0', available: true),
      );
      expect(find.text('External installation'), findsOneWidget);
      expect(find.text('1.0.0 → 1.1.0'), findsOneWidget);
      expect(find.byKey(update), findsNothing);
      expect(find.byKey(const ValueKey('agent-reload-runtime')), findsOneWidget);
      await show(const AgentUpdateInfo(backend: 'codex', maintenance: 'login'));
      expect(find.text('Maintenance in progress'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
