// Live end-to-end: real dartssh2 → real sshd → real PUA Host, through the
// local forward, logged in with DshClient. Opt-in:
//
//   DSH_APP_LIVE_SSH=1 \
//   DSH_APP_LIVE_SSH_PORT=22422 DSH_APP_LIVE_SSH_USER=$USER \
//   DSH_APP_LIVE_SSH_KEY=/path/to/throwaway_ed25519 \
//   DSH_APP_LIVE_SSH_HOST_PUB=/path/to/host_ed25519.pub \
//   flutter test test/remote/live_ssh_test.dart
//
// To test password authentication, supply DSH_APP_LIVE_SSH_PASSWORD instead of a key.
// Any sshd works. Without a system one, an unprivileged sshd on loopback is
// enough: host key + authorized_keys in a temp dir, `UsePAM no`,
// `StrictModes no`, `ListenAddress 127.0.0.1`, `Port 22422`, run with
// `/usr/bin/sshd -D -e -f <config>` (nothing in ~/.ssh is touched).
//
// Use a disposable account with a private home. The test installs PUA there
// exactly as a real login would and leaves the host running for reconnection.
import 'dart:io';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/remote/ssh/ssh_link.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final env = Platform.environment;
  final enabled = env['DSH_APP_LIVE_SSH'] == '1';
  final skip = enabled ? false : 'set DSH_APP_LIVE_SSH=1 (see file header)';

  late SshHostConfig config;
  late SshSecrets secrets;
  final links = <SshHostLink>[];

  // A bare Node host supports chats even without the desktop connector bundle.
  Future<void> checkHost(SshHostLink link, DshClient client) async {
    final managed = await client.connection.agentHostPing();
    expect(link.toolsAddress != null, managed);
    expect(client.canReachAgentBackends, isTrue);
  }

  setUpAll(() {
    if (!enabled) return;
    config = SshHostConfig(
      id: 'ssh-live',
      name: '本机 SSH',
      host: env['DSH_APP_LIVE_SSH_HOST'] ?? '127.0.0.1',
      port: int.parse(env['DSH_APP_LIVE_SSH_PORT'] ?? '22'),
      user: env['DSH_APP_LIVE_SSH_USER'] ?? env['USER']!,
      auth: env.containsKey('DSH_APP_LIVE_SSH_PASSWORD') ? SshAuthMethod.password : SshAuthMethod.privateKey,
      workingDirectory: '~/work',
    );
    secrets = config.auth == SshAuthMethod.password
        ? SshSecrets(password: env['DSH_APP_LIVE_SSH_PASSWORD'])
        : SshSecrets(privateKey: File(env['DSH_APP_LIVE_SSH_KEY']!).readAsStringSync());
  });

  tearDownAll(() async {
    if (!enabled) return;
    for (final link in links) {
      await link.close();
    }
  });

  SshHostLink link(SshHostConfig c, {HostKeyPrompter? prompt}) {
    final l = SshHostLink(
      config: c,
      loadSecrets: () async => secrets,
      promptHostKey: prompt,
      backoff: Backoff(initial: const Duration(milliseconds: 200), max: const Duration(seconds: 1), maxAttempts: 6),
    );
    links.add(l);
    return l;
  }

  test('host key preflight matches ssh-keygen', () async {
    final key = await fetchHostKey(config);
    final pub = env['DSH_APP_LIVE_SSH_HOST_PUB'];
    if (pub != null) {
      final expected = Process.runSync('ssh-keygen', ['-lf', pub]).stdout.toString().split(' ')[1];
      expect(key.fingerprint, expected);
    }
    expect(key.shortType, 'ED25519');
    config = config.copyWith(hostKeyType: () => key.type, hostKeyFingerprint: () => key.fingerprint);
  }, skip: skip);

  test(
    'connect to a PUA host and list its agents over SSH',
    () async {
      final l = link(config);
      final steps = <HostLinkStep>{};
      l.statuses.listen((s) {
        if (s.step != null) steps.add(s.step!);
      });
      final sw = Stopwatch()..start();
      final client = await l.open().timeout(const Duration(seconds: 90));
      // ignore: avoid_print
      print('connected in ${sw.elapsedMilliseconds} ms; remote port ${l.endpoint!.port}, local ${l.localPort}');
      expect(steps, HostLinkStep.values.toSet());
      expect(l.resolvedWorkingDirectory, '${l.endpoint!.home}/work');
      await checkHost(l, client);
      final channel = client.openAgentChannel();
      try {
        expect((await channel.request('list', {}) as Map)['backends'], isA<List>());
      } finally {
        await channel.dispose();
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a dropped SSH connection recovers and the same client keeps working',
    () async {
      final l = links.last;
      final client = l.currentClient!;
      l.debugDropTransport();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(l.status.phase, isNot(HostLinkPhase.connected));
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (!l.status.isConnected && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(l.status.isConnected, isTrue);
      expect(identical(l.currentClient, client), isTrue);
      await checkHost(l, client);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'second connection reuses the running PUA host',
    () async {
      final port = links.last.endpoint!.port;
      await links.last.close();
      final l = link(config);
      final client = await l.open().timeout(const Duration(seconds: 60));
      expect(l.endpoint!.port, port);
      await checkHost(l, client);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a wrong pinned key fails closed', () async {
    final l = link(config.copyWith(hostKeyFingerprint: () => 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'));
    await expectLater(
      l.open(),
      throwsA(isA<HostLinkError>().having((e) => e.kind, 'kind', HostLinkErrorKind.hostKeyMismatch)),
    );
  }, skip: skip);

  test(
    'app state: active SSH host exposes its capabilities and the configured cwd',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = MemorySecretStore();
      final c = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(store),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
          sshLinkFactoryProvider.overrideWithValue(
            (ref, cfg) =>
                SshHostLink(config: cfg, loadSecrets: () => ref.read(hostsProvider.notifier).loadSecrets(cfg.id)),
          ),
        ],
      );
      addTearDown(c.dispose);
      final hosts = c.read(hostsProvider.notifier);
      await hosts.ready;
      await hosts.saveSsh(config, secrets: secrets);
      c.read(activeHostProvider.notifier).select(HostRef.ssh(config.id));
      final sub = c.listen(activeConnectionProvider, (_, _) {});
      addTearDown(sub.close);
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (c.read(activeConnectionProvider).value == null && DateTime.now().isBefore(deadline)) {
        if (c.read(activeConnectionProvider).hasError) fail('${c.read(activeConnectionProvider).error}');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final conn = c.read(activeConnectionProvider).value!;
      expect(conn.label, '本机 SSH · SSH');
      expect(conn.hasDsh, isFalse);
      expect(conn.toolsAddress != null, await conn.client.connection.agentHostPing());
      expect(conn.workingDirectory, endsWith('/work'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a rejected key is a clear auth error', () async {
    final other = Directory.systemTemp.createTempSync('pua-live-key-');
    addTearDown(() => other.deleteSync(recursive: true));
    Process.runSync('ssh-keygen', ['-q', '-t', 'ed25519', '-N', '', '-f', '${other.path}/k']);
    final params = SshConnectParams(
      host: config.host,
      port: config.port,
      username: config.user,
      auth: SshAuthMethod.privateKey,
      secrets: SshSecrets(privateKey: File('${other.path}/k').readAsStringSync()),
    );
    await expectLater(
      DartSshTransport.connect(params, (_) => true),
      throwsA(isA<HostLinkError>().having((e) => e.kind, 'kind', HostLinkErrorKind.authFailed)),
    );
  }, skip: skip);
}
