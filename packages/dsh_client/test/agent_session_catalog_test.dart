import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  test('SSH sessions, catalog and chat share the owner relay without an extra feed link', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    server.listen((req) async {
      expect(req.uri.path, '/pua/client');
      final socket = await WebSocketTransformer.upgrade(req);
      socket.listen((data) {
        final request = jsonDecode(data as String) as Map;
        requests.add(request['op'] as String);
        if (request['op'] == 'attach') expect(request['thin'], true);
        if (request['op'] == 'catalog-watch') socket.add(jsonEncode({'op': 'session-catalog', 'sessions': []}));
        socket.add(
          jsonEncode({
            'id': request['id'],
            'ok': true,
            'result': {
              'key': 'custom/abc',
              'backendId': 'custom',
              'sessionId': 'abc',
              'sessions': [],
              'backends': [],
              'events': [],
            },
          }),
        );
      });
    });
    final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:1')))
      ..agentRelay = () => WebSocket.connect('ws://127.0.0.1:${server.port}/pua/client?ssh=lab');
    addTearDown(client.close);
    await client.agentBackends();
    await client.agentBackendSessions('custom');
    await client.watchAgentSessions('custom').first;
    final channel = client.openAgentChannel();
    addTearDown(channel.dispose);
    expect((await channel.attach('custom/abc')).session.key, 'custom/abc');
    expect(requests, ['list', 'sessions', 'catalog-watch', 'attach']);
  });
  test('the catalog receives early snapshots and recovers on the same owner socket', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final closed = Completer<void>();
    server.listen((req) async {
      final socket = await WebSocketTransformer.upgrade(req);
      socket.listen((data) {
        final request = jsonDecode(data as String) as Map;
        expect(request['op'], 'catalog-watch');
        expect(request['backend'], 'acp:agy');
        expect(request['cwd'], '/project');
        void push(Map<String, Object?> frame) => socket.add(jsonEncode({'op': 'session-catalog', ...frame}));
        push({'error': 'Session list unavailable'});
        socket.add(jsonEncode({'id': request['id'], 'ok': true, 'result': {}}));
        push({'sessions': []});
        push({
          'sessions': [
            {'id': 'a'},
            {'id': 'b'},
          ],
        });
      }, onDone: closed.complete);
    });
    final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
    addTearDown(client.close);
    final changes = await client.watchAgentSessions('acp:agy', cwd: '/project').take(3).toList();
    expect(changes.first.failed, isTrue);
    expect(changes.first.sessions, isNull);
    expect(changes[1].sessions, isEmpty);
    expect(changes.last.failed, isFalse);
    expect(changes.last.sessions!.map((s) => s.id), ['a', 'b']);
    await closed.future.timeout(const Duration(seconds: 3));
  });
}
