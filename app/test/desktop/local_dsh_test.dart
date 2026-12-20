@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/remote/computer/computer_link.dart';
import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../remote/support/agent_host_sources.dart';
import 'support/real_host.dart';

const _fake = '''
if (process.argv[2] === 'web') require('node:fs').writeFileSync(require('node:path').join(__dirname,'web-started'), '');
console.log('0.9.9');
''';

void _installFakeDsh(Directory folder, {String script = _fake}) {
  folder.createSync(recursive: true);
  File('${folder.path}/fake-dsh.js').writeAsStringSync(script);
  if (Platform.isWindows) {
    File('${folder.path}/dsh.cmd').writeAsStringSync('@node "%~dp0\\fake-dsh.js" %*\r\n');
  } else {
    final file = File('${folder.path}/dsh')
      ..writeAsStringSync('#!/bin/sh\nexec node "${folder.path}/fake-dsh.js" "\$@"\n');
    Process.runSync('chmod', ['+x', file.path]);
  }
}

void main() {
  test('the firewall of this computer can be read without asking for anything', () async {
    final result = await Process.run('node', [
      '--input-type=module',
      '-e',
      "import { firewallState } from './../runtime/agent-host/lib/gateway/firewall.js'; console.log(String(await firewallState()))",
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect('${result.stdout}'.trim(), Platform.isWindows ? anyOf('allowed', 'blocked', 'missing', 'null') : 'null');
  }, skip: missingForRealHost());

  final skip = missingForRealHost();
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('local dsh '));

  ProviderContainer open(LocalHostPlace place) {
    final container = ProviderContainer(
      overrides: [
        ...thisComputerOverrides(),
        localHostPlaceProvider.overrideWithValue(place),
        localComputerRetryProvider.overrideWithValue(const Duration(milliseconds: 200)),
        agentHostPackageProvider.overrideWith(
          (ref) async => AgentHostPackage(id: '2.0.0+1', files: agentHostSources()),
        ),
      ],
    );
    addTearDown(() async {
      // The controller would bring a stopped host up again: it goes first.
      AgentHostPlace? place;
      try {
        place = await (container.read(thisComputerProvider.notifier) as LocalComputerController).place().timeout(
          const Duration(seconds: 90),
        );
      } on TimeoutException {
        // It never came up.
      }
      container.dispose();
      if (place != null) {
        final connection = place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: place.port));
        try {
          await connection.changeAgentHost(action: 'stop');
        } on Object {
          // Gone already.
        }
        connection.close();
      }
      for (var i = 0; home.existsSync() && i < 40; i++) {
        try {
          home.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    });
    return container;
  }

  test('a computer connects to AgentHub without launching an installed DSH', () async {
    final bin = Directory('${home.path}/bin');
    _installFakeDsh(bin);
    final container = open(RealHost.placeIn(home, onPath: [bin.path]));
    final computer = container.read(thisComputerProvider.notifier) as LocalComputerController;
    final address = await computer.place();
    final link = ComputerLink(road: LoopbackRoad(() async => address));
    addTearDown(link.close);
    final client = await link.open();
    final snapshot = await client.agentBackends();
    expect(snapshot.backends.any((b) => b.id == 'acp:dsh' && b.installed), isTrue);
    expect(File('${bin.path}/web-started').existsSync(), isFalse);
  }, skip: skip);
}
