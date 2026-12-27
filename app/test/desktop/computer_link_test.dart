import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/computer/computer_link.dart';
import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException;
import 'package:flutter_test/flutter_test.dart';

class _Host {
  _Host._(this.server);

  final HttpServer server;
  Map<String, Object?> dsh = {'v': 1, 'installed': false};
  Map<String, Object?> started = {'v': 1, 'installed': true, 'running': true, 'port': 4000, 'token': 'dsh-token'};
  bool managed = false;
  int hostAnswers = 200;
  final seen = <String>[];

  static Future<_Host> start() async {
    final host = _Host._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    host.server.listen((request) async {
      final path = request.uri.path;
      host.seen.add('${request.method} $path');
      await request.drain<void>();
      Object? body;
      var status = 200;
      if (path == '/pua/v1/agent-host') {
        status = host.hostAnswers;
        body = {'v': 1, 'version': '2.1.0', 'build': 'abc', 'applicationTools': host.managed};
      } else if (path == '/pua/v1/dsh') {
        if (request.method == 'POST') host.dsh = host.started;
        body = host.dsh;
      } else {
        status = 404;
      }
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body ?? {}));
      await request.response.close();
    });
    return host;
  }

  Uri get uri => Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
}

class _Road implements ComputerRoad {
  _Road(this.host);

  final _Host host;
  final failures = <Object>[];
  var connects = 0;
  var drops = 0;
  var closed = false;

  @override
  void Function(GatewayException reason)? onBroken;

  @override
  Future<AgentsAddress> connectAgents() async {
    connects++;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return AgentsAddress(uri: host.uri, token: 'agents-token');
  }

  @override
  void dropConnections() => drops++;

  @override
  Future<void> close() async => closed = true;
}

void main() {
  late _Host host;
  late _Road road;
  final links = <ComputerLink>[];

  ComputerLink link({bool retryFirstOpen = true, Stream<void>? kicks}) {
    final made = ComputerLink(
      road: road,
      name: 'Desk',
      retryFirstOpen: retryFirstOpen,
      kicks: kicks,
      probeEvery: const Duration(milliseconds: 100),
      backoff: Backoff(
        initial: const Duration(milliseconds: 10),
        max: const Duration(milliseconds: 20),
        maxAttempts: 3,
      ),
    );
    links.add(made);
    return made;
  }

  setUp(() async {
    host = await _Host.start();
    road = _Road(host);
  });

  tearDown(() async {
    for (final each in links) {
      await each.close();
    }
    links.clear();
    await host.server.close(force: true);
  });

  for (final managed in [false, true]) {
    test('connecting never starts installed DSH (managed tools: $managed)', () async {
      host.managed = managed;
      host.dsh = {'v': 1, 'installed': true, 'running': false};
      final l = link();
      final client = await l.open();
      expect(l.toolsAddress?.uri, managed ? host.uri : null);
      expect(await client.agentHost!.call(), same(l.agents));
      expect(host.seen, ['GET /pua/v1/agent-host']);
    });
  }

  test('statuses go through the steps to connected', () async {
    final l = link();
    final seen = <HostLinkPhase>[];
    l.statuses.listen((s) => seen.add(s.phase));
    await l.open();
    expect(seen.first, HostLinkPhase.connecting);
    expect(seen.last, HostLinkPhase.connected);
  });

  test('a way that breaks is taken again, with a new try after a wait', () async {
    final l = link();
    await l.open();
    final phases = <HostLinkPhase>[];
    l.statuses.listen((s) => phases.add(s.phase));
    road.onBroken!(const GatewayException('closed'));
    await _until(() => phases.contains(HostLinkPhase.reconnecting) && l.status.isConnected);
    expect(road.connects, 2);
    expect(road.drops, greaterThan(0));
  });

  test('an unreachable computer is retried until it answers', () async {
    road.failures.addAll([const GatewayException('unreachable'), const GatewayException('unreachable')]);
    final l = link();
    await l.open();
    expect(road.connects, 3);
    expect(l.status.isConnected, isTrue);
  });

  test('one that does not know this device fails at once, and retrying does not help', () async {
    road.failures.add(const GatewayException('unknown'));
    final l = link();
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(l.status.phase, HostLinkPhase.failed);
    expect(l.status.error!.kind, HostLinkErrorKind.authFailed);
    expect(l.status.error!.retryable, isFalse);
    expect(road.connects, 1);
  });

  test('gives up after the retries and says how often', () async {
    road.failures.addAll(List.filled(10, const GatewayException('unreachable')));
    final l = link();
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(l.status.phase, HostLinkPhase.failed);
    expect(l.status.error!.retryable, isTrue);
    expect(road.connects, 4);
  });

  test('"test the connection" reports the first failure', () async {
    road.failures.add(const GatewayException('unreachable'));
    final l = link(retryFirstOpen: false);
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(road.connects, 1);
  });

  test('a host that stops answering is noticed and reconnected', () async {
    final l = link();
    await l.open();
    // A reconnect can last less than a polling interval.
    final reconnecting = l.statuses.firstWhere((s) => s.phase == HostLinkPhase.reconnecting);
    host.hostAnswers = 500;
    await reconnecting.timeout(const Duration(seconds: 10));
    final connected = l.statuses.firstWhere((s) => s.isConnected);
    host.hostAnswers = 200;
    await connected.timeout(const Duration(seconds: 10));
  });

  test('a kick while reconnecting skips the wait', () async {
    final kicks = StreamController<void>.broadcast();
    addTearDown(kicks.close);
    road.failures.add(const GatewayException('unreachable'));
    final l = ComputerLink(
      road: road,
      name: 'Desk',
      kicks: kicks.stream,
      backoff: Backoff(initial: const Duration(seconds: 30), max: const Duration(seconds: 30)),
    );
    links.add(l);
    final opened = l.open();
    await _until(() => l.status.phase == HostLinkPhase.reconnecting);
    kicks.add(null);
    await opened.timeout(const Duration(seconds: 5));
    expect(l.status.isConnected, isTrue);
  });

  test('closing closes the way', () async {
    final l = link();
    await l.open();
    await l.close();
    expect(road.closed, isTrue);
    expect(l.status.phase, HostLinkPhase.idle);
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue);
}
