import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket() : this._(StreamController<dynamic>(sync: true));
  _Socket._(this.incoming) : super(incoming.stream);
  final StreamController<dynamic> incoming;
  final sent = <Map<String, Object?>>[];
  Object? result;
  void push(Map<String, Object?> frame) => incoming.add(jsonEncode(frame));
  @override
  void add(dynamic data) {
    final request = jsonDecode(data as String) as Map<String, Object?>;
    sent.add(request);
    push({'id': request['id'], 'ok': true, 'result': result});
  }

  @override
  Future<void> close([int? code, String? reason]) => incoming.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RemoteCarrier extends DshCarrier {
  _RemoteCarrier(this.onCall);
  final Object? Function(String endpoint, Map<String, Object?> args) onCall;

  @override
  String get kind => 'fake-remote-scan';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      RpcOk(onCall(endpoint, args));

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Completer<DshMuxLink>().future;

  @override
  Future<void> close() async {}
}

void main() {
  test('native plugin targets are declared per action by the connected Host', () {
    final backend = AgentBackendInfo.fromJson({
      'id': 'custom',
      'features': {
        'nativePlugins': [
          {'id': 'marketplace-list', 'needsTarget': false},
          {'id': 'validate', 'needsTarget': true},
        ],
      },
    });
    expect(AgentBackendInfo.fromJson(backend.toSummaryJson()).features.nativePlugins, [
      (id: 'marketplace-list', needsTarget: false),
      (id: 'validate', needsTarget: true),
    ]);
    expect(AgentBackendInfo.fromJson({'id': 'custom'}).features.nativePlugins, isEmpty);
  });

  test('AgentBackendInfo parses v1 scan fields, getters and summary roundtrip', () {
    final full = AgentBackendInfo.fromJson({
      'id': 'claude',
      'label': 'Claude Code',
      'kind': 'native',
      'installed': false,
      'version': '2.1.346',
      'hint': 'install sdk',
      'install': {'kind': 'claude-sdk', 'version': '0.3.346'},
      'status': 'needs-component',
      'executablePath': r'C:\Users\dev\.local\bin\claude.exe',
      'source': 'local-bin',
      'offPath': true,
      'diagnostic': 'SDK missing',
      'overridePath': r'C:\custom\claude.exe',
      'cliFound': true,
    });
    expect(full.effectiveStatus, 'needs-component');
    expect(full.isNeedsComponent, isTrue);
    expect(full.isReady, isFalse);
    expect(full.isBroken, isFalse);
    expect(full.isChecking, isFalse);
    expect(full.cliFound, isTrue);
    expect(full.executablePath, r'C:\Users\dev\.local\bin\claude.exe');
    expect(full.source, 'local-bin');
    expect(full.offPath, isTrue);
    expect(full.diagnostic, 'SDK missing');
    expect(full.overridePath, r'C:\custom\claude.exe');

    final roundtrip = AgentBackendInfo.fromJson(full.toSummaryJson());
    expect(roundtrip.id, full.id);
    expect(roundtrip.status, full.status);
    expect(roundtrip.executablePath, full.executablePath);
    expect(roundtrip.source, full.source);
    expect(roundtrip.offPath, full.offPath);
    expect(roundtrip.overridePath, full.overridePath);
  });

  test('AgentBackendInfo stays compatible with legacy Hosts omitting status fields', () {
    final legacyClaudeWithCli = AgentBackendInfo.fromJson({
      'id': 'claude',
      'label': 'Claude Code',
      'kind': 'native',
      'installed': false,
      'version': '2.1.346',
      'install': {'kind': 'claude-sdk', 'version': '0.3.346'},
    });
    expect(legacyClaudeWithCli.status, isNull);
    expect(legacyClaudeWithCli.cliFound, isTrue);
    expect(legacyClaudeWithCli.isNeedsComponent, isTrue);

    final legacyAbsent = AgentBackendInfo.fromJson({
      'id': 'codex',
      'label': 'Codex',
      'kind': 'native',
      'installed': false,
      'install': {'kind': 'npm-global', 'version': '0.177.4'},
    });
    expect(legacyAbsent.cliFound, isFalse);
    expect(legacyAbsent.isNotInstalled, isTrue);

    final broken = AgentBackendInfo.fromJson({
      'id': 'codex',
      'label': 'Codex',
      'kind': 'native',
      'installed': false,
      'status': 'broken',
      'executablePath': r'C:\tools\codex.cmd',
      'diagnostic': 'node not found',
    });
    expect(broken.isBroken, isTrue);
    expect(broken.cliFound, isTrue);

    final checking = AgentBackendInfo.fromJson({
      'id': 'acp:kimi',
      'label': 'Kimi Code',
      'kind': 'acp',
      'installed': false,
      'status': 'checking',
      'executablePath': r'C:\Users\dev\AppData\Roaming\npm\gemini.cmd',
      'source': 'npm',
    });
    expect(checking.isChecking, isTrue);
    expect(checking.cliFound, isTrue);
  });

  test('AgentBackendsSnapshot strips live sessions in summary', () {
    final snapshot = AgentBackendsSnapshot.fromJson({
      'backends': [
        {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'status': 'ready'},
      ],
      'live': [
        {'key': 'claude/s1', 'backendId': 'claude', 'sessionId': 's1', 'cwd': '/w', 'status': 'running'},
      ],
    });

    final summary = AgentBackendsSnapshot.fromJson(snapshot.toSummaryJson());
    expect(summary.live, isEmpty);
    expect(summary.backends.single.id, 'claude');
  });

  test('agentBackends passes mode over HTTP and Remote carriers', () async {
    final queries = <Map<String, String>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      queries.add(Map<String, String>.from(req.uri.queryParameters));
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'v': 1,
            'backends': [
              {'id': 'codex', 'label': 'Codex', 'kind': 'native', 'installed': false, 'status': 'checking'},
            ],
            'live': const <Object?>[],
          }),
        )
        ..close();
    });

    final httpClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
    addTearDown(httpClient.close);
    final fast = await httpClient.agentBackends(lang: 'en', refresh: true, mode: 'fast', only: ['codex']);
    expect(fast.backends.single.isChecking, isTrue);
    expect(queries.single, {'lang': 'en', 'refresh': '1', 'only': '["codex"]', 'mode': 'fast'});

    final remoteCalls = <Map<String, Object?>>[];
    final carrier = _RemoteCarrier((endpoint, args) {
      expect(endpoint, agentBackendsCallEndpoint);
      final req = (args['request']! as Map).cast<String, Object?>();
      remoteCalls.add(req);
      if (req['op'] == 'backend-launch-args') {
        return {
          'ok': true,
          'result': {'args': req['args'] ?? '--example'},
        };
      }
      if (req['op'] == 'backend-path-set') {
        return {
          'ok': true,
          'result': {
            'backend': req['backend'],
            'overridePath': req['path'],
            'item': {
              'id': req['backend'],
              'label': 'Codex',
              'kind': 'native',
              'installed': true,
              'status': 'ready',
              'executablePath': req['path'],
              'overridePath': req['path'],
              'source': 'override',
            },
          },
        };
      }
      if (req['op'] == 'settings') {
        return {
          'ok': true,
          'result': {'idleMinutes': 30, 'maxLive': 4},
        };
      }
      return {
        'ok': true,
        'result': {'backends': const <Object?>[], 'live': const <Object?>[]},
      };
    });
    final remoteClient = DshClient.withCarrier(carrier);
    addTearDown(remoteClient.close);

    await remoteClient.agentBackends(lang: 'zh', refresh: false, mode: 'full', only: ['claude']);
    final setPath = await remoteClient.setAgentBackendPath('codex', r'D:\bin\codex.exe');
    expect(setPath.backend, 'codex');
    expect(setPath.overridePath, r'D:\bin\codex.exe');
    expect(setPath.item?.source, 'override');

    final cleared = await remoteClient.setAgentBackendPath('codex', null);
    expect(cleared.overridePath, isNull);

    expect(await remoteClient.agentLaunchArgs('codex'), '--example');
    expect(await remoteClient.agentLaunchArgs('codex', args: ''), '');

    expect(remoteCalls, [
      {
        'op': 'list',
        'lang': 'zh',
        'refresh': false,
        'only': ['claude'],
        'mode': 'full',
      },
      {'op': 'backend-path-set', 'backend': 'codex', 'path': r'D:\bin\codex.exe'},
      {'op': 'backend-path-set', 'backend': 'codex', 'path': null},
      {'op': 'backend-launch-args', 'backend': 'codex'},
      {'op': 'backend-launch-args', 'backend': 'codex', 'args': ''},
    ]);
  });

  test('AgentChannel sends list mode, backend-path-set', () async {
    final socket = _Socket();
    final channel = AgentChannel(() async => socket);
    addTearDown(channel.dispose);

    socket.result = {'backends': const <Object?>[], 'live': const <Object?>[]};
    await channel.list(lang: 'en', refresh: true, only: ['claude'], mode: 'fast');

    socket.result = {
      'backend': 'claude',
      'overridePath': '/opt/claude',
      'item': {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'status': 'ready'},
    };
    final pathResult = await channel.setAgentBackendPath('claude', '/opt/claude');
    expect(pathResult.item?.isReady, isTrue);

    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {
        'op': 'list',
        'lang': 'en',
        'refresh': true,
        'only': ['claude'],
        'mode': 'fast',
      },
      {'op': 'backend-path-set', 'backend': 'claude', 'path': '/opt/claude'},
    ]);
  });
}
