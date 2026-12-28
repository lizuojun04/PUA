import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/media/clip_source.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/agent_workspace.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/session/agent_conversation_panel.dart';
import 'package:dsh_app/ui/session/workspace_files.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Loopback extends HttpOverrides {}

class _Host extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _Chat extends AgentChatController {
  _Chat(this.view);
  final AgentChatView view;
  @override
  AgentChatView build() => view;
}

final _images = {
  for (final name in ['feishu', 'notion']) name: File('assets/connectors/$name.png').readAsBytesSync(),
};

class _Connection extends DshConnection {
  _Connection() : super(Uri.parse('http://127.0.0.1:9'));
  final calls = <Map>[];
  String version = 'feishu';

  @override
  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async {
    expect(path, endsWith('/agent-backends/channel'));
    return _Socket(calls, StreamController<dynamic>(), version);
  }
}

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket(this.calls, this.frames, this.version) : super(frames.stream);
  final String version;
  final List<Map> calls;
  final StreamController<dynamic> frames;

  @override
  void add(dynamic data) {
    final request = jsonDecode(data as String) as Map;
    calls.add(request);
    final root = request['path'] == '/root/workspace';
    final image = _images[version]!;
    final result = switch (request['action']) {
      'list' => {
        'entries': [
          if (root) {'name': 'docs', 'type': 'directory'} else {'name': '结果.txt', 'type': 'file', 'size': 5},
        ],
      },
      'read' => {'text': 'hello', 'lines': 1, 'eof': true, 'offset': 1},
      'poster' => {'data': base64Encode(image), 'durationMs': 79500},
      'stat' => {'absolutePath': request['path'], 'version': version, 'bytes': image.length},
      'bytes' => {
        'data': base64Encode(request['offset'] == 0 ? image.sublist(0, 32) : image.sublist(32)),
        'version': version,
        'eof': request['offset'] != 0,
        'bytes': image.length,
      },
      _ => throw StateError('unexpected request'),
    };
    frames.add(jsonEncode({'id': request['id'], 'ok': true, 'result': result}));
  }

  @override
  Future<void> close([int? code, String? reason]) async => frames.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(loadTestFonts);
  test('remote media requests only a poster until opened, then serves the selected byte range', () async {
    final conn = _Connection();
    final host = HostConnection(client: DshClient(conn), isLocal: false, hasDsh: false);
    addTearDown(host.client.close);
    final files = ArtifactFiles(
      connection: host,
      channel: const FilesChannel(),
      cacheRoot: () => throw StateError('a stream must not be materialized'),
      agentKey: (session) => 'agent/s1',
    );
    const path = '/root/workspace/demo.mp4';
    final poster = await workspacePoster(files, 'session', path);
    expect(poster.durationMs, 79500);
    expect(poster.bytes, _images['feishu']);
    expect(conn.calls.single['action'], 'poster');
    final source = await ClipSource.workspace(files, 'session', path);
    addTearDown(source.close);
    final client = _Loopback().createHttpClient(null)..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse(source.url));
    request.headers.set('range', 'bytes=0-31');
    final response = await request.close();
    expect(response.statusCode, 206);
    expect(response.contentLength, 32);
    expect(await response.expand((bytes) => bytes).toList(), _images['feishu']!.take(32));
    expect(conn.calls.map((m) => m['action']), ['poster', 'stat', 'bytes']);
    expect(conn.calls.last['length'], 32);
    expect(conn.calls.last['path'], path);
    final wrong = await client.getUrl(Uri.parse('${source.url}/other'));
    expect((await wrong.close()).statusCode, 404);
  });

  test('an image link reads versioned windows without DSH and refuses a different session', () async {
    final conn = _Connection();
    final host = HostConnection(client: DshClient(conn), isLocal: true, hasDsh: false);
    addTearDown(host.client.close);
    final cache = await Directory.systemTemp.createTemp('agent-image');
    addTearDown(() => cache.delete(recursive: true));
    const key = 'acp:agy/s1';
    final id = agentWorkspaceId(HostRef.local, key);
    final files = ArtifactFiles(
      connection: host,
      channel: const FilesChannel(),
      cacheRoot: () async => cache,
      agentKey: (session) => session == id ? key : null,
    );
    const link = Artifact(path: '/root/workspace/xhs_login_qr.png', origin: ArtifactOrigin.linked, turn: 0);
    Future<void> preview() async {
      final file = await files.materialize(id, link);
      final bytes = await file.readAsBytes();
      expect(bytes, _images[conn.version]);
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, greaterThan(0));
      frame.image.dispose();
      codec.dispose();
    }

    await preview();
    await preview();
    expect(conn.calls.where((c) => c['action'] == 'bytes').map((c) => c['offset']), [0, 32]);
    conn.version = 'notion';
    await preview();
    await expectLater(files.materialize(agentWorkspaceId(HostRef.local, 'other'), link), throwsA(isA<ArtifactError>()));
    expect(conn.calls.every((c) => c['key'] == key && c['path'] == link.path), isTrue);
  });
  for (final backend in ['acp:agy', 'codex', 'claude']) {
    testWidgets('$backend opens its own workspace and previews a file with DSH stopped', (tester) async {
      SharedPreferences.setMockInitialValues({});
      usePhoneView(tester);
      final conn = _Connection();
      final host = HostConnection(client: DshClient(conn), isLocal: true, hasDsh: false);
      final view = AgentChatView(
        backendId: backend,
        session: backend == 'claude'
            ? null
            : AgentLiveSession(
                key: '$backend/s1',
                backendId: backend,
                sessionId: 's1',
                cwd: '/root/workspace',
                status: 'idle',
              ),
        saved: backend == 'claude' ? (sessionId: 's1', cwd: '/root/workspace', title: 'Saved') : null,
      );
      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(_Host.new),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(host)),
            agentBackendsProvider.overrideWith((ref) async => null),
            agentChatProvider.overrideWith(() => _Chat(view)),
          ],
          const Scaffold(body: AgentConversationPanel()),
        ),
      );
      await pumpFrames(tester);
      final row = find.byKey(const ValueKey('agent-overview-workspace'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await pumpFrames(tester, 12);
      expect(find.byType(WorkspaceFilesTab), findsOneWidget);
      expect(conn.calls.first['path'], '/root/workspace');
      await tester.tap(find.text('docs'));
      await pumpFrames(tester, 12);
      await tester.tap(find.text('结果.txt'));
      await pumpFrames(tester, 12);
      expect(find.byType(FilePreviewPage), findsOneWidget);
      expect(
        conn.calls.any((call) => call['action'] == 'read' && call['path'] == '/root/workspace/docs/结果.txt'),
        isTrue,
      );
      expect(conn.calls.every((call) => call['op'] == 'workspace' && call['key'] == '$backend/s1'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await host.client.close();
    });
  }
}
