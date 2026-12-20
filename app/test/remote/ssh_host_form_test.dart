import 'dart:convert';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_ssh.dart';

void main() {
  Future<ProviderContainer> pump(WidgetTester tester, SshHostConfig config, FakeSshServer server) async {
    usePhoneSurface(tester);
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([config.toJson()]),
    });
    final secrets = MemorySecretStore({SshSecrets.passwordKey(config.id): 'synthetic-password'});
    await tester.pumpWidget(
      goldenApp(
        brightness: Brightness.light,
        overrides: [
          secretStoreProvider.overrideWithValue(secrets),
          sshTransportFactoryProvider.overrideWithValue(server.connect),
        ],
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  Navigator.of(context)
                      .push<void>(MaterialPageRoute(builder: (_) => SshHostFormPage(existing: config))),
              child: const Text('Open host'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open host'));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(SshHostFormPage)));
  }

  testWidgets('editing a migrated profile has only SSH credentials and the PUA workspace', (tester) async {
    final server = FakeSshServer();
    final config = SshHostConfig.fromJson({
      ...sampleSsh.toJson(),
      'dshMode': 'attachOnly',
      'remotePort': 4080,
      'launchCommand': 'ignored',
    })!;
    final container = await pump(tester, config, server);
    await tester.ensureVisible(find.byType(Switch));
    await tester.pumpAndSettle();
    for (final label in ['DSH', '启动命令', '只连接', '远端 DSH 端口', 'DSH 登录令牌', '重启托管 DSH']) {
      expect(find.text(label), findsNothing);
    }
    expect(find.textContaining('PUA Host'), findsWidgets);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    final saved = container.read(hostsProvider).ssh.single;
    expect(saved, sampleSsh.copyWith(compression: false));
    final raw = (await SharedPreferences.getInstance()).getString(HostsController.prefsKey)!;
    expect(raw, isNot(contains('dshMode')));
    expect(server.connects, isEmpty);
  });
}
