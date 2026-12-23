import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/workspace/directory_picker.dart';
import 'package:dsh_app/ui/workspace/workspace_switcher.dart';
import 'package:dsh_app/ui/workspace/workspaces_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

class _Launcher extends StatelessWidget {
  const _Launcher(this.open);

  final void Function(BuildContext context) open;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(onPressed: () => open(context), child: const Text('open')),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await _settle(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  goldenBoth(
    'drawer_workspace',
    () => HomeShell(chatBuilder: (_) => const SizedBox.expand(), initiallyOpen: true),
    overrides: () {
      final host = sampleWorkspaceHost()..pinned = ['s4'];
      return workspaceOverrides(host);
    },
    before: _settle,
  );

  goldenBoth(
    'workspace_sheet',
    () => HomeShell(chatBuilder: (_) => const SizedBox.expand(), initiallyOpen: true),
    overrides: () => workspaceOverrides(sampleWorkspaceHost()),
    before: (tester) async {
      await _settle(tester);
      await tester.tap(find.descendant(of: find.byType(WorkspaceSwitcher), matching: find.byType(InkWell)));
      await _settle(tester);
    },
  );

  goldenBoth(
    'directory_locations',
    () => _Launcher((context) => showDirectoryPicker(context, title: '添加工作区', confirmLabel: '添加')),
    overrides: () => workspaceOverrides(sampleWorkspaceHost()),
    before: _open,
  );

  goldenBoth(
    'directory_browser',
    () => const DirectoryBrowserPage(start: '/root/code', confirmLabel: '添加'),
    overrides: () => workspaceOverrides(sampleWorkspaceHost()),
    before: _settle,
  );

  goldenBoth(
    'workspaces_page',
    () => const WorkspacesPage(),
    overrides: () => workspaceOverrides(sampleWorkspaceHost()),
    before: _settle,
  );

  goldenBoth(
    'workspaces_page_empty',
    () => const WorkspacesPage(),
    overrides: () => workspaceOverrides(FakeWorkspaceHost(), prefs: const WorkspacePrefs(loaded: true)),
    before: _settle,
  );

  goldenBoth(
    'workspace_actions',
    () => const WorkspacesPage(),
    overrides: () => workspaceOverrides(sampleWorkspaceHost()),
    before: (tester) async {
      await _settle(tester);
      await tester.tap(find.text('dsh-app'));
      await _settle(tester);
    },
  );
}
