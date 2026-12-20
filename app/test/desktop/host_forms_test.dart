import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/host_jobs.dart';
import 'package:dsh_app/ui/remote/primary_agent_row.dart';
import 'package:dsh_app/ui/remote/ssh_config_hosts.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:dsh_app/ui/shell/page_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Offline extends RemoteConnectionController {
  _Offline(super.host);
  @override
  Future<HostConnection?> build() async => null;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    debugDesktop = true;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => debugDesktop = false);

  testWidgets('choose a config alias up front and save it without manual credentials', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1650, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SshHostConfig? saved;
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  saved = await Navigator.of(context)
                      .push<SshHostConfig>(MaterialPageRoute(builder: (_) => const SshHostFormPage())),
              child: const Text('add'),
            ),
          ),
        ),
        overrides: [
          operatingSystemProvider.overrideWithValue('linux'),
          sshAliasesProvider.overrideWith((_) async => ['qh01', 'lab']),
        ],
      ),
    );
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('qh01'), findsOneWidget);
    expect(find.text('用户名'), findsNothing);
    final fields = find.byType(TextField);
    expect(tester.getSize(fields.first).width, greaterThan(1450));
    expect(tester.getTopLeft(fields.first).dx, 1650 - tester.getTopRight(fields.first).dx);
    expect(find.text('OpenSSH'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('私钥'), findsOneWidget);
    expect(find.text('DSH'), findsNothing);
    expect(find.text('只连接'), findsNothing);
    await tester.tap(find.text('qh01'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fields.first).controller!.text, 'qh01');
    await tester.enterText(fields.first, 'Cluster');
    await tester.tap(find.text('lab'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(saved?.name, 'Cluster');
    expect(saved?.host, 'lab');
    expect(saved?.auth, SshAuthMethod.openSsh);
    expect(saved?.needsStoredSecrets, isFalse);
  });

  testWidgets('secondary pages match the settings gutters while resizing', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const body = Key('page content');
    await tester.pumpWidget(
      testApp(
        AppPage.list(
          title: 'Page',
          children: const [
            Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(key: body, height: 44),
            ),
          ],
        ),
      ),
    );
    for (final width in [1810.0, 1040.0, 720.0]) {
      await tester.binding.setSurfaceSize(Size(width, 720));
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byKey(body));
      expect(rect.left, 48);
      expect(width - rect.right, 48);
    }
    debugDesktop = false;
    expect(AppPage.sideFor(1200), 240);
  });

  testWidgets('jobs form labels stay clear of the previous field on focus', (tester) async {
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) =>
                TextButton(onPressed: () => showHostJobs(context, ref), child: const Text('jobs')),
          ),
        ),
        overrides: [
          agentNewChatCwdProvider.overrideWithValue(null),
          remoteConnectionProvider.overrideWith2(_Offline.new),
        ],
      ),
    );
    await tester.tap(find.text('jobs'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    await tester.tap(fields.at(1));
    await tester.pumpAndSettle();
    for (final (index, label) in ['任务名称', '工作目录', 'Shell 命令'].indexed) {
      final rect = tester.getRect(fields.at(index));
      final caption = tester.getRect(find.text(label));
      expect(caption.bottom, lessThan(rect.top));
      if (index > 0) expect(caption.top, greaterThan(tester.getBottomLeft(fields.at(index - 1)).dy));
      expect(rect.left, tester.getTopLeft(fields.first).dx);
      expect(rect.right, tester.getTopRight(fields.first).dx);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the effective new chat agent is named for both follow and fixed choices', (tester) async {
    await tester.pumpWidget(
      testApp(
        const Scaffold(
          body: PrimaryAgentRow(
            options: [
              AgentEngineOption(backendId: 'codex', iconId: 'codex', label: 'Codex'),
              AgentEngineOption(backendId: 'acp:agy', iconId: 'acp:agy', label: 'Antigravity'),
            ],
          ),
        ),
        overrides: [activeAgentBackendProvider.overrideWithValue('acp:agy')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Antigravity'), findsOneWidget);
    await tester.tap(find.text('默认主代理'));
    await tester.pumpAndSettle();
    expect(find.textContaining('新建对话将使用 Antigravity'), findsOneWidget);
    await tester.tap(find.text('Codex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('默认主代理'));
    await tester.pumpAndSettle();
    expect(find.textContaining('新建对话将使用 Codex'), findsOneWidget);
  });
}
