import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/shell/drawer/folder_sheets.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import '../support/english_preview.dart';
import '../workspace/support.dart';
import 'support.dart';

class _FakeChat extends StatelessWidget {
  const _FakeChat();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Widget _shell() => HomeShell(chatBuilder: (_) => const _FakeChat(), initiallyOpen: true);

List<Override> _drawer({
  bool empty = false,
  Map<String, Object> prefs = const {},
  Map<String, PendingKind> pending = const {},
  Set<String> unread = const {},
}) {
  SharedPreferences.setMockInitialValues(prefs);
  final host = FakeWorkspaceHost();
  if (!empty) {
    for (final s in sampleSessions()) {
      host.seedSession(s.sessionId, s.title!, s.updatedAt, running: s.running);
    }
  }
  host.seedWorkspace('/root/workspace', title: 'default-workspace');
  return [
    ...workspaceOverrides(host, prefs: const WorkspacePrefs(loaded: true), current: 's2'),
    pendingInteractionsProvider.overrideWith(() => FixedPending(pending)),
    unreadSessionIdsProvider.overrideWithValue(unread),
  ];
}

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HomeShell)));

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> Function(WidgetTester) _before([Future<void> Function(WidgetTester tester)? then]) => (tester) async {
  addTearDown(_container(tester).read(activeConnectionProvider).value!.client.close);
  await _settle(tester);
  await then?.call(tester);
};

void main() {
  setUpAll(loadEmojiFont);

  goldenBoth('drawer_g9_empty', _shell, overrides: () => _drawer(empty: true), before: _before());

  goldenBoth(
    'drawer_g9_folders',
    _shell,
    overrides: () => _drawer(prefs: storedView(sampleFolders), pending: {'s5': PendingKind.approval}, unread: {'s6'}),
    before: _before(),
  );

  testWidgets('drawer_g9_folders (en)', (tester) async {
    useEnglish();
    await tester.runAsync(loadGoldenFonts);
    usePhoneSurface(tester);
    final overrides = _drawer(prefs: storedView(sampleFolders), pending: {'s5': PendingKind.approval}, unread: {'s6'});
    await tester.pumpWidget(goldenApp(home: inEnglish(_shell()), brightness: Brightness.light, overrides: overrides));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await _before()(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/en_drawer_g9_folders_light.png'));
  });

  goldenBoth(
    'drawer_g9_filter',
    _shell,
    overrides: () =>
        _drawer(prefs: storedView(sampleFolders), pending: {'s5': PendingKind.approval, 's3': PendingKind.question}),
    before: _before((tester) async {
      _container(tester).read(drawerFilterProvider.notifier).set(DrawerFilter.pending);
      await _settle(tester);
    }),
  );

  goldenBoth(
    'drawer_g9_select',
    _shell,
    overrides: () => _drawer(prefs: storedView(sampleFolders)),
    before: _before((tester) async {
      _container(tester).read(drawerSelectionProvider.notifier)
        ..start('s2')
        ..toggle('s4');
      await _settle(tester);
    }),
  );

  goldenBoth(
    'drawer_g9_folder_editor',
    _shell,
    overrides: () => _drawer(prefs: storedView(sampleFolders)),
    before: _before((tester) async {
      final context = tester.element(find.byType(HomeShell));
      showFolderEditor(context, initial: sampleFolders.folders.first);
      await _settle(tester);
    }),
  );

  goldenBoth(
    'drawer_archive_undo',
    _shell,
    overrides: () => _drawer(),
    before: _before((tester) async {
      await tester.longPress(find.widgetWithText(SessionTile, '给设置页加深色模式'));
      await _settle(tester);
      await tester.tap(find.text('归档'));
      await _settle(tester);
    }),
  );

  goldenBoth(
    'drawer_archive_undo_bulk',
    _shell,
    overrides: () => _drawer(),
    before: _before((tester) async {
      _container(tester).read(drawerSelectionProvider.notifier)
        ..start('s2')
        ..toggle('s4');
      await _settle(tester);
      await tester.tap(find.text('归档'));
      await _settle(tester);
    }),
  );
}
