import 'dart:io';

import 'package:dsh_app/remote/ssh/agent_host_link.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/remote/ssh/open_ssh_transport.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:dsh_app/remote/ssh/ssh_link.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_host_sources.dart';
import 'support/local_computer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test(
    'PUA installs in a private home without DSH or a system service',
    () async {
      final home = await Directory.systemTemp.createTemp('pua user ');
      final computer = LocalComputer(home);
      final link = AgentHostLink(() async => computer);
      addTearDown(() async {
        try {
          if ((await link.find()).service != null) await link.stop();
        } finally {
          await link.close();
          await computer.discard();
        }
      });
      final pkg = AgentHostPackage(id: '2.1.0+1', files: agentHostSources());
      expect(await link.runningPua(), isNull);
      final first = await link.startPua(pkg);
      final next = (await link.runningPua())!;
      expect(first.port, next.port);
      expect(next.home, home.path);
      expect(File('${home.path}/.pua/bin/pua').existsSync(), isTrue);
      expect(Directory('${home.path}/no-dsh').existsSync(), isFalse);
      expect(Directory('${home.path}/.dsh').existsSync(), isFalse);
    },
    skip: missingForAgentHost(),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'a stale address is replaced once and reconnect skips deployment',
    () async {
      final home = await Directory.systemTemp.createTemp('pua ssh ');
      final probe = AgentHostLink(() async => LocalComputer(home));
      addTearDown(() async {
        try {
          if ((await probe.find()).service != null) await probe.stop();
        } finally {
          await probe.close();
          await LocalComputer(home).discard();
        }
      });
      final expired = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final record = File('${home.path}/.pua/agents/host.json');
      await record.create(recursive: true);
      await record.writeAsString('{"url":"http://127.0.0.1:${expired.port}","token":"expired"}');
      await expired.close();
      Future<int> connect(LocalComputer computer) async {
        final link = SshHostLink(
          config: const SshHostConfig(id: 'test', name: 'test', host: 'loopback', user: 'test'),
          loadSecrets: () async => const SshSecrets(password: 'synthetic'),
          transportFactory: (_, _) async => computer,
          retryFirstOpen: false,
        );
        try {
          await link.open();
          return link.endpoint!.port;
        } finally {
          await link.close();
        }
      }

      final port = await connect(LocalComputer(home));
      final next = LocalComputer(home);
      expect(await connect(next), port);
      expect(next.scripts, 1);
    },
    skip: missingForAgentHost(),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('host suggestions merge the CLI registry with literal OpenSSH aliases', () async {
    final home = await Directory.systemTemp.createTemp('pua-hosts');
    addTearDown(() => home.delete(recursive: true));
    await Directory('${home.path}/.pua/hosts').create(recursive: true);
    await File('${home.path}/.pua/hosts/lab').create();
    await Directory('${home.path}/.ssh').create();
    await File('${home.path}/.ssh/config').writeAsString('Host lab qh01 # notes\nHost * !skip *.local -option\n');
    expect(await OpenSshTransport.aliases(home.path), ['lab', 'qh01']);
  });

  test('OpenSSH includes are relative to ~/.ssh, may be nested and never run commands', () async {
    final home = await Directory.systemTemp.createTemp('pua ssh ');
    addTearDown(() => home.delete(recursive: true));
    final ssh = '${home.path}/.ssh';
    await Directory('$ssh/conf.d').create(recursive: true);
    await File('$ssh/config').writeAsString('Host="lab"\nInclude conf.d/*.conf missing/*\nHost build');
    await File('$ssh/conf.d/cluster.conf').writeAsString(
      'Include config "~/more hosts"\nhost qh01 qh02 # note\nHost !skip *.example.org\nMatch exec "exit 1"',
    );
    await File('${home.path}/more hosts').writeAsString('Host other qh02');
    expect(await OpenSshTransport.aliases(home.path), ['lab', 'other', 'qh02', 'qh01', 'build']);
  });

  final alias = Platform.environment['PUA_TEST_SSH'];
  test(
    'OpenSSH uses the same running PUA host after disconnect',
    () async {
      final config = SshHostConfig(
        id: 'ssh-test',
        name: alias!,
        host: alias,
        user: 'OpenSSH',
        auth: SshAuthMethod.openSsh,
      );
      final restored = SshHostConfig.fromJson(config.toJson())!;
      Future<int> connect() async {
        final link = SshHostLink(
          config: restored,
          localHost: () async {
            final path =
                Platform.environment['PUA_TEST_HOST_FILE'] ?? '${Platform.environment['HOME']}/.pua/agents/host.json';
            return AgentHostPlace.parse(await File(path).readAsString())!;
          },
          loadSecrets: () async => throw StateError('no passwords'),
          retryFirstOpen: false,
        );
        try {
          final client = await link.open();
          expect(client.agentRelay, isNotNull);
          final channel = client.openAgentChannel();
          try {
            final info = await channel.request('info', {}) as Map;
            expect(link.toolsAddress != null, info['applicationTools'] == true);
            expect((await client.watchHostState().first).data['jobs'], isA<List>());
            expect((await channel.request('list', {}) as Map)['backends'], isA<List>());
          } finally {
            await channel.dispose();
          }
          return link.endpoint!.port;
        } finally {
          await link.close();
        }
      }

      expect(await connect(), await connect());
    },
    skip: alias == null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
