import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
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
