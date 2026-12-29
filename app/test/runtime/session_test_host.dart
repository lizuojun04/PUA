import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';

class SessionTestHost {
  SessionTestHost._(this.server) {
    server.listen(_handle);
  }
  static Future<SessionTestHost> start() async =>
      SessionTestHost._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
  final HttpServer server;
  Uri get baseUri => Uri.parse('http://127.0.0.1:${server.port}');
  final sockets = <WebSocket>[];
  final _eventIds = <WebSocket, String>{};
  final clients = <DshClient>[];

  int generation = 0;
  Future<DshClient> connect({bool startMux = true}) async {
    final client = await DshClient.connect(
      baseUri: baseUri,
      token: 'test',
      startMux: startMux,
      muxOptions: const MuxOptions(autoReconnect: false),
    );
    clients.add(client);
    return client;
  }

  Future<void> _handle(HttpRequest req) async {
    if (req.uri.path == '/' && req.uri.queryParameters['token'] == 'test') {
      req.response
        ..statusCode = 303
        ..headers.set('location', './')
        ..headers.add('set-cookie', 'dsh-auth-signal=v1.test; Path=/; HttpOnly');
      await req.response.close();
      return;
    }
    if (req.headers.value('cookie') != 'dsh-auth-signal=v1.test') {
      req.response.statusCode = 401;
      await req.response.close();
      return;
    }
    if (req.uri.path == '/api/remote.mux') {
      final ws = await WebSocketTransformer.upgrade(req);
      sockets.add(ws);
      generation++;
      ws.listen((raw) {
        final f = jsonDecode(raw as String) as Map;
        if (f['type'] == 'open' && f['endpoint'] == r'$events') {
          _eventIds[ws] = f['streamId'] as String;
          _event(ws, {
            'type': 'ready',
            'clientId': 'client-$generation',
            'host': {'home': '/test'},
          });
        }
      });
      return;
    }
    await reply(req, {
      'error': {'code': 'not-found'},
    }, status: 404);
  }

  static Future<void> reply(HttpRequest req, Object value, {int status = 200}) async {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(value));
    await req.response.close();
  }

  void _event(WebSocket socket, Map<String, Object?> value) =>
      socket.add(jsonEncode({'type': 'item', 'streamId': _eventIds[socket], 'value': value}));
  void event(Map<String, Object?> value) => _event(sockets.last, value);
  Future<MuxEventProvenance> proof(DshClient client, {String session = 'task', bool running = false}) async {
    final receipt = client.mux.hostEventReceipts.firstWhere((r) => r.event is SessionStatusEvent);
    event({
      'type': 'emit',
      'event': 'api-session/status',
      'args': [session, running],
    });
    return (await receipt).provenance;
  }

  Future<void> close() async {
    for (final client in clients) {
      await client.close();
    }
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
