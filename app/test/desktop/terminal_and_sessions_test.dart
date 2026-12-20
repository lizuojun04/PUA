import 'dart:io';

import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_app/ui/terminal/terminal_open.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void main() {
  test('local terminal inherits the workspace as a directory, never shell input', () async {
    final folder = await Directory.systemTemp.createTemp('PUA test ; ');
    addTearDown(() => folder.delete(recursive: true));
    final program = File('${folder.path}/terminal');
    await program.writeAsString('#!/bin/sh\npwd > opened\n');
    await Process.run('chmod', ['700', program.path]);
    expect(await launchLinuxTerminal(folder.path, programs: ['missing-terminal-fixture', program.path]), isTrue);
    expect((await File('${folder.path}/opened').readAsString()).trim(), folder.path);
    expect(await launchLinuxTerminal(folder.path, programs: ['/bin/false']), isFalse);
  }, skip: !Platform.isLinux);

  testWidgets('terminal failure is a centered dismissible dialog', (tester) async {
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => terminalUnavailable(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await pumpFrames(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.byIcon(AppIcons.close));
    await pumpFrames(tester);
    expect(find.byType(Dialog), findsNothing);
  });

  test('session names sort case insensitively with a stable tie breaker', () {
    final rows = [
      for (final title in ['Z', 'b', 'A', 'a']) AgentSessionSummary(id: title, title: title, cwd: '/w'),
    ];
    rows.sort(compareSessionNames);
    expect(rows.map((s) => s.id), ['A', 'a', 'b', 'Z']);
  });
}
