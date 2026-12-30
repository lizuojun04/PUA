import 'advertised_modes.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/agent_transcript_cache.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/host_projection.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AgentSocket extends StreamView<dynamic> implements WebSocket {
  _AgentSocket(_FakeAgentServer host) : this._(host, StreamController<dynamic>());
  _AgentSocket._(this.host, this.incoming) : super(incoming.stream);

  final _FakeAgentServer host;
  final StreamController<dynamic> incoming;

  void push(Map<String, Object?> frame) {
    if (!incoming.isClosed) incoming.add(jsonEncode(frame));
  }

  @override
  void add(dynamic data) {
    final req = jsonDecode(data as String) as Map<String, Object?>;
    host.requests.add(req);
    final op = req['op'];
    if (op == 'link') {
      push({
        'id': req['id'],
        'ok': false,
        'error': {'code': 'unknown-op', 'message': 'no links'},
      });
      return;
    }
    final handler = host.handlers[op];
    if (handler != null) {
      handler(req, this);
    } else {
      push({'id': req['id'], 'ok': true, 'result': <String, Object?>{}});
    }
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (!incoming.isClosed) unawaited(incoming.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAgentServer {
  final requests = <Map<String, Object?>>[];
  final handlers = <String, void Function(Map<String, Object?> req, _AgentSocket socket)>{};
  _AgentSocket? lastSocket;

  DshClient client() => DshClient(_FakeAgentConn(this));
}

class _FakeAgentConn extends DshConnection {
  _FakeAgentConn(this.server) : super(Uri.parse('http://127.0.0.1:9'));
  final _FakeAgentServer server;

  @override
  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async =>
      server.lastSocket = _AgentSocket(server);
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this._backend);
  final String _backend;
  @override
  String? build() => _backend;
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

Map<String, Object?> _attachment(
  String backend,
  String sessionId, {
  String mode = 'default',
  List<Map<String, Object?>> events = const [],
}) => {
  'key': '$backend/$sessionId',
  'backendId': backend,
  'sessionId': sessionId,
  'cwd': '/work',
  'status': 'idle',
  'capabilities': {
    'permissions': true,
    'modes': {
      'current': mode,
      'options': [
        for (final m in fixtureModes(backend)) {'id': m.id, 'label': m.label},
      ],
    },
  },
  'events': events,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Host commands use the advertised invocation and change in place during an active turn', () async {
    const host = HostRef.ssh('command-host');
    final dir = await Directory.systemTemp.createTemp('agent_command_');
    addTearDown(() => dir.delete(recursive: true));
    final cache = AgentTranscriptCache(root: () async => dir);
    addTearDown(cache.flush);
    SharedPreferences.setMockInitialValues({});
    final server = _FakeAgentServer();
    server.handlers['open'] = (request, socket) =>
        socket.push({'id': request['id'], 'ok': true, 'result': _attachment('claude', 's1')});
    server.handlers['submit'] = (request, socket) => socket.push({
      'id': request['id'],
      'ok': true,
      'result': {'accepted': true, 'command': true},
    });
    final client = server.client();
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'command-host'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final controller = container.read(agentChatProvider.notifier);
    expect(await controller.send('/initial'), isTrue);
    Future<void> push(List<Map<String, Object?>> events) async {
      server.lastSocket!.push({'op': 'events', 'key': 'claude/s1', 'events': events});
      await Future<void>.delayed(Duration.zero);
    }

    await push([
      {'type': 'turn.start', 'turn': 1},
      {
        'type': 'commands.changed',
        'commands': [
          {'name': 'status', 'invocation': 'agent:status', 'execution': 'host'},
        ],
      },
    ]);
    expect(container.read(agentChatProvider).running, isTrue);
    expect(await controller.send('/agent:status check'), isTrue);
    final request = server.requests.lastWhere((r) => r['op'] == 'submit');
    final input = request['input'] as Map;
    expect(input['text'], '/agent:status check');
    expect(request['placement'], 'turn');
    expect(container.read(agentChatProvider).pending, isNull);
    await push([
      {'type': 'command.result', 'name': 'status', 'id': input['clientMessageId'], 'text': 'OK'},
      {'type': 'commands.changed', 'commands': []},
    ]);
    final view = container.read(agentChatProvider);
    expect(view.capabilities.commands, isEmpty);
    expect(view.transcript.outputs.single.text, 'OK');
    expect(server.requests.any((r) => r['op'] == 'commands'), isFalse);
  });

  test('a fresh chat shows the declared default and never caches process reload requirements', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [
      activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
      agentBackendsProvider.overrideWith((ref) async => null),
      agentFeaturesProvider('sample').overrideWithValue(
        const AgentFeatures({'defaultMode': 'full-access', 'defaultModes': ['default', 'full-access']}),
      ),
    ]);
    addTearDown(container.dispose);
    final provider = agentChatDefaultsProvider('sample');
    final sub = container.listen(provider, (_, _) {});
    addTearDown(sub.close);
    expect(container.read(provider).mode, 'full-access');
    await container.read(provider.notifier).learn(
      const AgentSessionCapabilities(modes: [
        AgentOption(id: 'default', label: 'Default', reload: true),
        AgentOption(id: 'full-access', label: 'Full Access'),
      ]),
    );
    expect(container.read(provider).modes.first.reload, isFalse);
    expect(container.read(provider).mode, 'full-access');
  });

  test('mode helpers only grant advertised bypass modes', () {
    expect(agentModeIsBypass('bypassPermissions'), isTrue);
    expect(agentModeIsBypass('full-access'), isTrue);
    expect(agentModeIsBypass('danger-full-access'), isTrue);
    expect(agentModeIsBypass('default'), isFalse);
    expect(agentModeIsBypass('acceptEdits'), isFalse);
    expect(agentModeIsBypass(null), isFalse);
  });

  test('leaving during creation detaches the late attachment without closing a shared session', () async {
    SharedPreferences.setMockInitialValues({});
    final server = _FakeAgentServer();
    final client = server.client();
    addTearDown(client.close);
    final opening = Completer<void Function()>();
    server.handlers['open'] = (request, socket) => opening.complete(() {
      socket.push({'id': request['id'], 'ok': true, 'result': _attachment('peer', 'pending', mode: 'default')});
    });
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('peer'))),
        activeAgentBackendProvider.overrideWithValue('peer'),
        chatConnectionProvider.overrideWithValue(HostConnection(client: client, isLocal: false, kind: HostKind.ssh)),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(agentChatProvider.notifier);
    final pending = controller.send('hello');
    final finish = await opening.future.timeout(const Duration(seconds: 3));
    await controller.newChat();
    finish();
    await pending;
    await Future<void>.delayed(Duration.zero);
    expect(server.requests.where((r) => r['op'] == 'close'), isEmpty);
    expect(server.requests.where((r) => r['op'] == 'detach').single['key'], 'peer/pending');
  });

  test('explicit wake joins in one open and a late catalog cannot replace the next chat', () async {
    SharedPreferences.setMockInitialValues({});
    final server = _FakeAgentServer();
    final client = server.client();
    addTearDown(client.close);
    final catalog = Completer<void Function()>();
    server.handlers['attach'] = (request, socket) => socket.push({
      'id': request['id'],
      'ok': false,
      'error': {'code': 'not-live', 'message': 'session closed'},
    });
    server.handlers['preview'] = (request, socket) => socket.push({
      'id': request['id'],
      'ok': true,
      'result': {
        'events': [
          {'type': 'user.message', 'id': 'u1', 'text': 'preview', 'source': 'user', 'blocks': []},
        ],
      },
    });
    server.handlers['open'] = (request, socket) {
      final live = _attachment('peer', 'recent');
      live['capabilities'] = {'catalogPending': true, 'permissions': true};
      socket.push({'id': request['id'], 'ok': true, 'result': live});
    };
    server.handlers['capabilities'] = (request, socket) => catalog.complete(() {
      socket.push({
        'id': request['id'],
        'ok': true,
        'result': {
          'models': {'current': 'other'},
        },
      });
    });
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('lab'))),
        activeAgentBackendProvider.overrideWithValue('peer'),
        agentFeaturesProvider('peer').overrideWithValue(const AgentFeatures({'supportsPreviewBeforeWake': true})),
        chatConnectionProvider.overrideWithValue(HostConnection(client: client, isLocal: false, kind: HostKind.ssh)),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(agentChatProvider.notifier);
    await controller.resume(const AgentSessionSummary(id: 'recent', cwd: '/work', title: 'Test'));
    expect(container.read(agentChatProvider).asleep, isTrue);
    server.requests.clear();
    await controller.wake();
    final finish = await catalog.future.timeout(const Duration(seconds: 3));
    expect(server.requests.where((r) => r['op'] == 'attach'), isEmpty);
    expect(server.requests.singleWhere((r) => r['op'] == 'open')['deferCatalog'], isTrue);
    expect(container.read(agentChatProvider).capabilities.permissions, isTrue);
    await controller.newChat();
    finish();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(agentChatProvider).model, isNull);
  });

  test('sleeping Codex refreshes a stale cache without spawning a session', () async {
    const host = HostRef.ssh('pc-stale');
    final tempDir = await Directory.systemTemp.createTemp('agent_perm_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-stale.codex': jsonEncode({'mode': 'default'}),
      'agent_session.ssh.pc-stale.codex': jsonEncode({'sessionId': 's-old', 'cwd': '/work', 'title': 'Old chat'}),
    });

    final cache = AgentTranscriptCache(root: () async => tempDir);
    addTearDown(cache.flush);
    cache.write('ssh.pc-stale', 'codex/s-old', [
      {'type': 'session.ready', 'permissionMode': 'default'},
      {
        'type': 'user.message',
        'id': 'u1',
        'seq': 1,
        'time': 1,
        'source': 'user',
        'text': 'hello',
        'blocks': <Object?>[],
      },
    ]);

    final server = _FakeAgentServer();
    server.handlers['attach'] = (req, s) => s.push({
      'id': req['id'],
      'ok': false,
      'error': {'code': 'not-live', 'message': 'session closed'},
    });
    var revision = 2;
    server.handlers['preview'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': {
        'hasEarlier': true,
        'events': [
          {
            'type': 'user.message',
            'id': 'u$revision',
            'seq': 1,
            'time': 2,
            'source': 'user',
            'text': 'revision $revision',
            'blocks': <Object?>[],
          },
        ],
      },
    });
    final client = server.client();
    addTearDown(client.close);

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('codex')),
        agentFeaturesProvider('codex').overrideWithValue(const AgentFeatures({'supportsPreviewBeforeWake': true})),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-stale'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final chatSub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(chatSub.close);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final view = container.read(agentChatProvider);
    expect(view.asleep, isTrue);
    expect(view.items.whereType<UserChatItem>().last.text, 'revision 2');
    revision++;
    await container
        .read(agentChatProvider.notifier)
        .resume(const AgentSessionSummary(id: 's-old', title: 'Old chat', cwd: '/work'));
    expect(container.read(agentChatProvider).items.whereType<UserChatItem>().last.text, 'revision 3');
    expect(server.requests.any((req) => req['op'] == 'open'), isFalse);
  });

  test('asleep chat stores pending mode without mutating global defaults and applies it on resume', () async {
    const host = HostRef.ssh('pc-asleep');
    final tempDir = await Directory.systemTemp.createTemp('agent_perm_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-asleep.claude': jsonEncode({'mode': 'default'}),
      'agent_session.ssh.pc-asleep.claude': jsonEncode({'sessionId': 's-old', 'cwd': '/work', 'title': 'Old chat'}),
    });

    final cache = AgentTranscriptCache(root: () async => tempDir);
    addTearDown(cache.flush);
    cache.write('ssh.pc-asleep', 'claude/s-old', [
      {'type': 'session.ready', 'permissionMode': 'default'},
      {
        'type': 'user.message',
        'id': 'u1',
        'seq': 1,
        'time': 1,
        'source': 'user',
        'text': 'hello',
        'blocks': <Object?>[],
      },
    ]);

    final server = _FakeAgentServer();
    server.handlers['attach'] = (req, s) => s.push({
      'id': req['id'],
      'ok': false,
      'error': {'code': 'not-live', 'message': 'session closed'},
    });
    server.handlers['open'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': _attachment('claude', 's-old', mode: (req['mode'] as String?) ?? 'default'),
    });
    server.handlers['submit'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': {'accepted': true},
    });

    final client = server.client();
    addTearDown(client.close);

    final container = ProviderContainer(
      overrides: [
        hostPreferencesProvider.overrideWith(
          (ref) => {
            'defaults': {
              'claude': {'mode': 'default'},
            },
          },
        ),
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentFeaturesProvider('claude').overrideWithValue(
          const AgentFeatures({
            'defaultModes': ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
          }),
        ),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-asleep'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final chatSub = container.listen(agentChatProvider, (_, _) {});
    final defSub = container.listen(agentChatDefaultsProvider('claude'), (_, _) {});
    addTearDown(chatSub.close);
    addTearDown(defSub.close);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(container.read(agentChatProvider).asleep, isTrue);
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');

    container.read(agentChatProvider.notifier).setPendingMode('bypassPermissions');

    final controls = container.read(agentChatControlsProvider);
    expect(controls.view.mode, 'bypassPermissions');
    expect(controls.view.capabilities.modes.map((m) => m.id), contains('bypassPermissions'));
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');

    expect(await container.read(agentChatProvider.notifier).send('continue'), isTrue);

    final openReq = server.requests.singleWhere((r) => r['op'] == 'open');
    expect((openReq['target'] as Map)['kind'], 'resume');
    expect(openReq['mode'], 'bypassPermissions');
    expect(server.requests.where((r) => r['op'] == 'mode'), isEmpty);

    final view = container.read(agentChatProvider);
    expect((view.started, view.mode, view.isBypassMode), (true, 'bypassPermissions', true));
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');
  });

  test('opening errors name the failed phase and leave the first message available to retry', () async {
    const host = HostRef.ssh('pc-startup');
    SharedPreferences.setMockInitialValues({});
    final server = _FakeAgentServer();
    final client = server.client();
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('dsh')),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: host.id),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    for (final failure in ['session/new timed out', 'Internal error']) {
      server.handlers['open'] = (req, s) => s.push({
        'id': req['id'],
        'ok': false,
        'error': {'code': 'failed', 'message': failure},
      });
      expect(await container.read(agentChatProvider.notifier).send('帮我安装xiaohongshu-mcp'), isFalse);
      final view = container.read(agentChatProvider);
      expect(view.pending, isNull);
      expect(view.opening, isFalse);
      expect(view.sessionId, isNull);
      expect(
        view.error,
        failure == 'Internal error' ? appL10n.agentCreateFailed('dsh') : appL10n.agentCreateTimeout('dsh'),
      );
    }
    expect(server.requests.where((r) => r['op'] == 'submit'), isEmpty);
  });

  test('create defers default mode to the Host, setMode surfaces errors, and approval keeps the option and leaves the mode unchanged', () async {
    const host = HostRef.ssh('pc-live');
    final tempDir = await Directory.systemTemp.createTemp('agent_perm_live_');
    addTearDown(() => tempDir.delete(recursive: true));
    final cache = AgentTranscriptCache(root: () async => tempDir);
    addTearDown(cache.flush);

    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-live.claude': jsonEncode({'mode': 'bypassPermissions'}),
    });

    final server = _FakeAgentServer();
    server.handlers['open'] = (req, s) =>
        s.push({'id': req['id'], 'ok': true, 'result': _attachment('claude', 's1', mode: 'acceptEdits')});
    server.handlers['submit'] = (req, s) => s.push({
      'id': req['id'],
      'ok': true,
      'result': {'accepted': true},
    });

    var failNextMode = false;
    server.handlers['mode'] = (req, s) {
      if (failNextMode) {
        s.push({
          'id': req['id'],
          'ok': false,
          'error': {'code': 'failed', 'message': 'root check refused'},
        });
        return;
      }
      final mode = req['mode']! as String;
      s.push({
        'id': req['id'],
        'ok': true,
        "result": {"mode": mode},
      });
    };

    final client = server.client();
    addTearDown(client.close);

    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(host)),
        agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
        agentTranscriptCacheProvider.overrideWithValue(cache),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(
            HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: 'pc-live'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(agentChatProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(await container.read(agentChatProvider.notifier).send('hi'), isTrue);
    final openReq = server.requests.singleWhere((r) => r['op'] == 'open');
    expect((openReq['target'] as Map)['kind'], 'create');
    expect(openReq['mode'], isNull);
    expect(container.read(agentChatProvider).mode, 'acceptEdits');

    failNextMode = true;
    final err = await container.read(agentChatProvider.notifier).setMode('plan');
    expect(err, 'root check refused');
    expect(container.read(agentChatProvider).error, 'root check refused');
    expect(container.read(agentChatProvider).mode, 'acceptEdits');
    failNextMode = false;

    server.lastSocket!.push({
      'op': 'events',
      'key': 'claude/s1',
      'events': [
        {
          'type': 'permission.request',
          'request': {
            'requestId': 'p-new',
            'toolName': 'Bash',
            'options': [
              {'id': 'o1', 'kind': 'allow-once', 'label': 'Allow once'},
              {'id': 'o2', 'kind': 'reject', 'label': 'Reject'},
            ],
          },
        },
      ],
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final reqNew = container.read(agentChatProvider).approvals.single;
    final mode = container.read(agentChatProvider).mode;
    server.handlers['permission'] = (req, s) => s.push({'id': req['id'], 'ok': true, 'result': {}});
    await container.read(agentChatProvider.notifier).respondOption(reqNew, reqNew.agentOptions.last);
    expect(container.read(agentChatProvider).mode, mode);
    expect(server.requests.singleWhere((r) => r['op'] == 'permission')['decision'], {
      'kind': 'reject',
      'optionId': 'o2',
    });
  });
}
