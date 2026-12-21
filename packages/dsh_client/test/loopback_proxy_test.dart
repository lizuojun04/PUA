import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/host_http.dart';
import 'package:test/test.dart';

Future<void> main() async {
  if (Platform.environment['PUA_TEST_LOOPBACK'] case final String target) {
    final loopback = Uri.parse(target);
    final connection = AgentHostPlace(port: loopback.port, token: 'test').connection(loopback);
    try {
      await connection.agentHostPing();
      await connection.getBounded('/file', maxBytes: 128);
      await connection.readSessionsInBackground();
      final socket = await connection.connectWebSocket('/ws');
      await socket.close();
      final remote = DshConnection(Uri.parse('http://example.invalid'));
      try {
        await remote.get('/remote');
      } finally {
        remote.close();
      }
    } finally {
      connection.close();
    }
    return;
  }

  test('local Hosts include IPv6 and exclude lookalike DNS names', () {
    for (final host in ['localhost', '127.0.0.1', '127.0.0.2', '[::1]']) {
      expect(isLoopbackHost(Uri.parse('http://$host')), isTrue, reason: host);
    }
    expect(isLoopbackHost(Uri.parse('http://localhost.example')), isFalse);
  });

  test('only off-machine requests go to the environment proxy', () async {
    final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => host.close(force: true));
    addTearDown(() => proxy.close(force: true));
    final direct = <String>[], forwarded = <String>[];
    host.listen((request) async {
      direct.add(request.uri.path);
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close();
      } else if (request.uri.path == '/api/session/list') {
        final rpc = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'type': 'server-response',
            'rpcId': rpc['rpcId'],
            'result': {
              'ok': true,
              'value': {'items': []},
            },
          }),
        );
        await request.response.close();
      } else {
        request.response.write('{"v":1,"version":"test"}');
        await request.response.close();
      }
    });
    proxy.listen((request) {
      forwarded.add(request.uri.path);
      request.response.close();
    });
    final address = 'http://127.0.0.1:${proxy.port}';
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['test/loopback_proxy_test.dart'],
      environment: {
        'PUA_TEST_LOOPBACK': 'http://127.0.0.1:${host.port}',
        'http_proxy': address,
        'HTTP_PROXY': address,
        'no_proxy': '',
        'NO_PROXY': '',
      },
    );
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(direct, ['/pua/v1/agent-host', '/file', '/api/session/list', '/ws']);
    expect(forwarded, ['/remote']);
  });
}
