import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/remote/host_hive_links.dart';
import 'package:dsh_app/remote/host_lease.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late AgentHostPlace place;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    place = AgentHostPlace(port: server.port, token: 'test-only');
  });
  tearDown(() => server.close(force: true));

  test('concurrent desktop views acquire a single paired route and detect disconnect once', () async {
    final road = DaemonRoad(() async => place, 'pc');
    addTearDown(road.close);
    final broken = Completer<void>();
    road.onBroken = (_) => broken.complete();
    final responses = <HttpResponse>[];
    server.listen((req) async {
      expect(req.uri.path, '/pua/connections');
      expect(req.headers.value(HttpHeaders.authorizationHeader), 'Bearer test-only');
      expect(jsonDecode(await utf8.decoder.bind(req).join()), {'kind': 'computer', 'alias': 'pc'});
      responses.add(req.response);
      req.response.bufferOutput = false;
      req.response.writeln(jsonEncode({'port': 3456, 'token': 'fixture'}));
      await req.response.flush();
    });
    final addresses = await Future.wait([road.connectAgents(), road.connectAgents()]);
    expect(responses, hasLength(1));
    expect(addresses.map((a) => a.uri.port), [3456, 3456]);
    await responses.single.close();
    await broken.future;
    await road.connectAgents();
    expect(responses, hasLength(2));
    await road.close();
  });

  test('the phone or desktop controls Hive links on its selected owner connection only', () async {
    final address = AgentsAddress(uri: Uri.http('127.0.0.1:${server.port}'), token: place.token);
    final client = address.connect();
    addTearDown(client.close);
    final actions = <String>[];
    bool linked = false;
    server.listen((req) async {
      expect(req.uri.path, '/pua/cli');
      expect(req.headers.value(HttpHeaders.authorizationHeader), 'Bearer test-only');
      final body = jsonDecode(await utf8.decoder.bind(req).join());
      expect(body['op'], 'hosts');
      actions.add(body['action']);
      if (body['action'] != 'list') {
        expect(body['alias'], 'lab');
        linked = body['action'] == 'link';
      }
      req.response.write(
        jsonEncode({
          'hosts': [
            {'alias': 'lab', 'name': 'Research', 'linked': linked},
          ],
        }),
      );
      await req.response.close();
    });
    expect(await hostHiveLinks(client), {'lab': (name: 'Research', linked: false)});
    expect(await hostHiveLinks(client, alias: 'lab', enabled: true), {'lab': (name: 'Research', linked: true)});
    expect(await hostHiveLinks(client, alias: 'lab'), {'lab': (name: 'Research', linked: false)});
    client.cookie = null;
    await expectLater(hostHiveLinks(client), throwsA(isA<SocketException>()));
    expect(actions, ['list', 'link', 'list', 'unlink', 'list']);
  });

  test('closing a desktop window releases its SSH lease', () async {
    final closed = Completer<void>();
    server.listen((req) async {
      expect(jsonDecode(await utf8.decoder.bind(req).join()), {'kind': 'ssh', 'alias': 'test-pc'});
      final socket = await req.response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n{"controlPath":"/tmp/fixture"}\n');
      await socket.flush();
      await socket.drain<void>();
      socket.destroy();
      closed.complete();
    });
    final lease = await HostLease.open(place, 'ssh', 'test-pc');
    expect(lease.address['controlPath'], '/tmp/fixture');
    lease.close();
    await Future.wait([closed.future, lease.done]);
  });
}
