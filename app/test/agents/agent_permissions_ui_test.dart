import 'advertised_modes.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dsh_app/state/attachments.dart';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_install_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/state/risk_notice_store.dart';
import 'package:dsh_app/state/run_activity.dart';
import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_mode_sheet.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/chat/agent_chat_screen.dart';
import 'package:dsh_app/ui/chat/artifact_preview.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:dsh_app/ui/chat/dock/todo_bar.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart';
import 'package:dsh_app/state/agent_workspace.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_app/ui/chat/widgets/approval_card.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/remote/agent_settings_page.dart';
import 'package:dsh_app/ui/remote/model_channels_page.dart';
import 'package:dsh_app/ui/session/agent_conversation_panel.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _TestRiskStore implements RiskNoticeStore {
  @override
  Future<bool> silenced(String id) async => false;

  @override
  Future<void> silence(String id) async {}
}

class _NoEngineSettings extends EngineSettingsController {
  @override
  Future<EngineSettings?> build() async => null;
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _RecordedRemoval extends AgentInstalls {
  final calls = <String>[];

  @override
  Future<String?> update(AgentBackendInfo backend, String version, {bool exact = false, bool verified = false}) async {
    calls.add('${backend.id}/$version/$exact/$verified');
    return null;
  }

  @override
  Future<String?> toggleBackend(AgentBackendInfo backend) async {
    calls.add('${backend.id}/${!backend.enabled!}');
    return null;
  }

  @override
  Future<String?> uninstall(AgentBackendInfo backend, String target) async {
    calls.add('${backend.id}/$target');
    return null;
  }
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this._backend);
  final String? _backend;
  @override
  String? build() => _backend;
}

class _ScriptedAgentChat extends AgentChatController {
  _ScriptedAgentChat(this.initial, {this.setModeError});

  AgentChatView initial;
  String? setModeError;
  final setModeCalls = <String>[];
  final pendingModeCalls = <String?>[];

  @override
  AgentChatView build() {
    ref.keepAlive();
    return initial;
  }

  void emit(AgentChatView next) => state = next;

  @override
  Future<String?> setMode(String mode) async {
    setModeCalls.add(mode);
    if (setModeError != null) return setModeError;
    final nextCaps = state.capabilities.copyWith(mode: mode);
    state = state.withCapabilities(nextCaps);
    return null;
  }

  @override
  void setPendingMode(String? mode) {
    pendingModeCalls.add(mode);
    state = AgentChatView(
      backendId: state.backendId,
      transcript: state.transcript,
      saved: state.saved,
      pendingMode: mode,
      capabilities: state.capabilities,
    );
  }
}

ApprovalRequest _extApproval(
  String id, {
  String? callId,
  String toolName = 'bash',
  bool allowAlways = true,
  String allowAlwaysLabel = 'Always allow git status',
}) => ApprovalRequest(
  eventId: id,
  sessionId: 's1',
  callId: callId,
  toolName: toolName,
  raw: {
    'options': [
      {'id': 'once', 'kind': 'allow-once', 'label': 'Allow once'},
      if (allowAlways) {'id': 'always', 'kind': 'allow-always', 'label': allowAlwaysLabel},
      if (allowAlways) {'id': 'session', 'kind': 'allow-always', 'label': 'Allow for session'},
      {'id': 'reject', 'kind': 'reject', 'label': 'Reject'},
    ],
  },
);

AgentChatView _liveView(String backendId, {String mode = 'default'}) => AgentChatView(
  backendId: backendId,
  session: AgentLiveSession(
    key: '$backendId/s1',
    backendId: backendId,
    sessionId: 's1',
    cwd: '/work/dsh',
    status: 'idle',
  ),
  capabilities: AgentSessionCapabilities(
    mode: mode,
    imageLimits: const AgentImageLimits(
      mediaTypes: ['image/png'],
      maxImageBytes: 4096,
      maxMessageImageBytes: 8192,
      maxImagesPerMessage: 2,
      maxImageDimension: 1024,
      maxImagePixels: 1048576,
    ),
    modeCommand: backendId == 'codex' ? 'approvals' : 'permissions',
    modes: fixtureModes(backendId),
  ),
);

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    debugDesktop = false;
  });

  testWidgets('ApprovalCard preserves DSH native behavior and splits external actions honestly', (tester) async {
    usePhoneView(tester);

    const dshReq = ApprovalRequest(eventId: 'd1', sessionId: 's1', toolName: 'bash');
    await tester.pumpWidget(
      testApp(
        overrides: [riskNoticeStoreProvider.overrideWithValue(_TestRiskStore())],
        Scaffold(
          body: ApprovalCard(request: dshReq, onRespond: (_, _) async {}),
        ),
      ),
    );
    expect(find.text('允许本次'), findsOneWidget);
    expect(find.text('本对话都允许'), findsNothing);
    expect(find.text('本对话全部放行'), findsNothing);

    final choices = <String>[];
    final extReq = _extApproval('e1', allowAlways: true, allowAlwaysLabel: 'Always allow git status');
    final toolView = ToolView.of(
      const ToolChatItem(
        callId: 'c1',
        name: 'bash',
        arguments: '{"command":"git status -sb","description":"查看工作区状态"}',
        status: ToolStatus.awaitingApproval,
      ),
    );
    await tester.pumpWidget(
      testApp(
        overrides: [riskNoticeStoreProvider.overrideWithValue(_TestRiskStore())],
        Scaffold(
          body: ApprovalCard(
            request: extReq,
            view: toolView,
            onRespond: (_, _) async {},
            onOption: (_, option) async => choices.add(option.id),
          ),
        ),
      ),
    );
    expect(find.text('Allow once'), findsOneWidget);
    expect(find.text('Always allow git status'), findsOneWidget);
    expect(find.text('本对话全部放行'), findsNothing);
    await tester.tap(find.text('Allow for session'));
    await pumpFrames(tester);
    expect(choices, ['session']);

    final noAlwaysReq = _extApproval('e2', allowAlways: false);
    await tester.pumpWidget(
      testApp(
        overrides: [riskNoticeStoreProvider.overrideWithValue(_TestRiskStore())],
        Scaffold(
          body: ApprovalCard(request: noAlwaysReq, onRespond: (_, _) async {}, onOption: (_, _) async {}),
        ),
      ),
    );
    expect(find.text('Allow for session'), findsNothing);
    expect(find.text('Allow once'), findsOneWidget);
    expect(find.text('本对话全部放行'), findsNothing);
  });

  testWidgets('ToolGroupRow shows the native options for each request', (tester) async {
    usePhoneView(tester);
    final reqNoAlways = _extApproval('p1', callId: 'c1', allowAlways: false);
    final reqWithAlways = _extApproval(
      'p3',
      callId: 'c3',
      allowAlways: true,
      allowAlwaysLabel: 'Always allow npm test',
    );
    final items = <ChatItem>[
      ToolChatItem(
        callId: 'c1',
        name: 'bash',
        arguments: '{"command":"rm -rf tmp"}',
        status: ToolStatus.awaitingApproval,
        pendingApproval: reqNoAlways,
      ),
      const ToolChatItem(
        callId: 'c2',
        name: 'read',
        arguments: '{"file_path":"README.md"}',
        status: ToolStatus.succeeded,
      ),
      ToolChatItem(
        callId: 'c3',
        name: 'bash',
        arguments: '{"command":"npm test"}',
        status: ToolStatus.awaitingApproval,
        pendingApproval: reqWithAlways,
      ),
    ];

    await tester.pumpWidget(
      testApp(
        overrides: [
          settingsProvider.overrideWith(() => TestSettings()),
          agentChatProvider.overrideWith(() => _ScriptedAgentChat(_liveView('claude'))),
        ],
        Scaffold(
          body: AgentChatList(
            items: items,
            turns: const [],
            running: true,
            onRespond: (_, _) async {},
            onOption: (_, _) async {},
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.byType(ApprovalCard), findsNWidgets(2));
    expect(find.text('Allow once'), findsNWidgets(2));
    expect(find.text('Always allow npm test'), findsOneWidget);
    expect(find.text('Allow for session'), findsOneWidget);
  });

  testWidgets('AGY keeps unfinished steps in Progress, opens its trajectory and routes image links to its workspace', (
    tester,
  ) async {
    usePhoneView(tester);
    const path = '/root/workspace/xhs_login_qr.png';
    final transcript = AgentTranscript()
      ..reset([
        {'type': 'turn.start', 'turn': 1, 'time': 1},
        {'type': 'user.message', 'seq': 1, 'id': 'u', 'time': 1, 'text': 'Show workspace QR', 'source': 'user'},
        {
          'type': 'todo.write',
          'items': [
            {'content': 'scan', 'status': 'in_progress'},
          ],
        },
        {
          'type': 'assistant.message',
          'seq': 2,
          'time': 2,
          'anchor': 'm',
          'attemptId': 'a',
          'canonical': true,
          'blocks': [
            {'type': 'text', 'text': '[xhs_login_qr.png]($path)'},
          ],
          'usage': {'input': 10, 'output': 4},
        },
        {
          'type': 'turn.end',
          'turn': 1,
          'time': 3,
          'reason': {'kind': 'completed'},
        },
      ]);
    final controller = _ScriptedAgentChat(
      AgentChatView(
        backendId: 'agy',
        transcript: transcript,
        session: AgentLiveSession(
          key: 'agy/s1',
          backendId: 'agy',
          sessionId: 's1',
          cwd: '/root/workspace',
          status: 'idle',
        ),
      ),
    );
    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
          localConnectionProvider.overrideWith(NoLocalEngine.new),
          sessionsProvider.overrideWith(() => FakeSessions()),
          engineSettingsProvider.overrideWith(_NoEngineSettings.new),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('agy')),
          artifactFilesProvider.overrideWithValue(
            ArtifactFiles(connection: fakeConnection, channel: const FilesChannel()),
          ),
          agentChatProvider.overrideWith(() => controller),
          settingsProvider.overrideWith(() => TestSettings()),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const AgentChatScreen(),
      ),
    );
    await pumpFrames(tester);

    final id = agentWorkspaceId(HostRef.local, 'agy/s1');
    expect(find.byType(TodoBar), findsNothing);
    final markdown = find.byType(GptMarkdown).first;
    final scope = MarkdownImageScope.maybeOf(tester.element(markdown));
    expect(scope?.sessionId, id);
    expect(scope?.baseDir, '/root/workspace');
    final container = ProviderScope.containerOf(tester.element(markdown), listen: false);
    expect(container.read(sessionArtifactsProvider(id)).single.files.single.path, path);
    tester.widget<GptMarkdown>(markdown).onLinkTap!(path, '');
    await pumpFrames(tester);
    final preview = tester.widget<ArtifactPreviewPage>(find.byType(ArtifactPreviewPage));
    expect(preview.sessionId, id);
    expect(preview.artifact.path, path);
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: AgentConversationPanel()),
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentChatProvider.overrideWith(() => _ScriptedAgentChat(controller.initial)),
        ],
      ),
    );
    await pumpFrames(tester);
    await tester.tap(find.text('轨迹').first);
    await pumpFrames(tester);
    expect(find.byType(TrajectoryTab), findsOneWidget);
    expect(find.text('Show workspace QR'), findsOneWidget);
    await tester.tap(find.text('进度').first);
    await pumpFrames(tester);
    expect(find.textContaining('最后上报'), findsOneWidget);
    expect(find.text('scan'), findsOneWidget);
  });

  Future<void> pumpChat(WidgetTester tester, _ScriptedAgentChat controller) async {
    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
          localConnectionProvider.overrideWith(NoLocalEngine.new),
          sessionsProvider.overrideWith(() => FakeSessions()),
          engineSettingsProvider.overrideWith(_NoEngineSettings.new),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('codex')),
          agentChatProvider.overrideWith(() => controller),
          settingsProvider.overrideWith(() => TestSettings()),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const AgentChatScreen(),
      ),
    );
    await pumpFrames(tester);
  }

  for (final desktop in [true, false]) {
    testWidgets('Host activity on reattach and live tool progress (desktop=$desktop)', (tester) async {
      debugDesktop = desktop;
      if (!desktop) usePhoneView(tester);
      AgentChatView snapshot(Map<String, dynamic>? activity) => AgentChatView(
        backendId: 'codex',
        session: _liveView('codex').session,
        transcript: AgentTranscript()
          ..status = activity == null ? 'idle' : 'running'
          ..activity = activity,
      );
      final controller = _ScriptedAgentChat(snapshot({'kind': 'compaction'}));
      await pumpChat(tester, controller);
      RunActivity? current() => tester.widget<ActivityStripRise>(find.byType(ActivityStripRise)).activity;
      expect(current()?.kind, ActivityKind.compaction);
      controller.emit(snapshot({'kind': 'tool', 'name': 'search', 'callId': '1', 'message': 'Reading docs'}));
      await pumpFrames(tester);
      expect(current()?.kind, ActivityKind.tool);
      expect(current()?.detail, 'Reading docs');
      controller.emit(snapshot(null));
      await pumpFrames(tester);
      expect(current(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Shift+Left opens a pending Codex question and settlement closes it', (tester) async {
    debugDesktop = true;
    final transcript = AgentTranscript()
      ..reset([
        {'type': 'turn.start', 'turn': 1},
        {'type': 'session.status', 'status': 'requires-action'},
        {
          'type': 'question.request',
          'request': {
            'requestId': 'q',
            'questions': [
              {
                'id': 'topic',
                'question': 'Which topic?',
                'options': [
                  {'label': 'Docs'},
                ],
              },
            ],
          },
        },
      ]);
    final controller = _ScriptedAgentChat(
      AgentChatView(backendId: 'codex', session: _liveView('codex').session, transcript: transcript),
    );
    await pumpChat(tester, controller);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await pumpFrames(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('Docs')), findsOneWidget);
    controller.emit(_liveView('codex'));
    await pumpFrames(tester);
    expect(find.byType(Dialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Linux paste and picker show removable thumbnails for agents with native image support',
    (tester) async {
      debugDesktop = true;
      final controller = _ScriptedAgentChat(_liveView('codex'));
      final picker = FakePicker()..images = [DraftAttachment.sniff('pick.png', tinyPng)];
      var image = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('pua/image_clipboard'), (call) async {
        expect(call.method, 'readPng');
        return image ? tinyPng : null;
      });
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' ? {'text': 'hello'} : null,
      );
      await tester.pumpWidget(
        testApp(
          overrides: [
            attachmentPickerProvider.overrideWithValue(picker),
            activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
            localConnectionProvider.overrideWith(NoLocalEngine.new),
            sessionsProvider.overrideWith(() => FakeSessions()),
            engineSettingsProvider.overrideWith(_NoEngineSettings.new),
            agentBackendsProvider.overrideWith((ref) async => null),
            agentBackendChoiceProvider.overrideWith(() => _FixedChoice('codex')),
            agentChatProvider.overrideWith(() => controller),
            settingsProvider.overrideWith(() => TestSettings()),
            riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
          ],
          const AgentChatScreen(),
        ),
      );
      await pumpFrames(tester);

      final field = find.byType(TextField).last;
      Future<void> paste() async {
        await tester.tap(field);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await pumpFrames(tester);
      }

      final thumbs = find.descendant(of: find.byType(ComposerTray), matching: find.byType(Image));
      await paste();
      expect(thumbs, findsOneWidget);
      expect(tester.getBottomLeft(thumbs).dy, lessThan(tester.getTopLeft(field).dy));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      image = false;
      await paste();
      expect(tester.widget<TextField>(field).controller!.text, 'hello');
      await tester.tap(find.byType(AttachButton));
      await pumpFrames(tester);
      await tester.tap(find.text('相册'));
      await pumpFrames(tester);
      expect(thumbs, findsNWidgets(2));
      await tester.tap(find.bySemanticsLabel('移除「pick.png」'));
      await pumpFrames(tester);
      expect(thumbs, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: !Platform.isLinux,
  );

  testWidgets('AgentChatScreen moves permissions to plus and one-tap resets bypass', (tester) async {
    usePhoneView(tester);
    final controller = _ScriptedAgentChat(_liveView('claude', mode: 'default'));

    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
          localConnectionProvider.overrideWith(NoLocalEngine.new),
          sessionsProvider.overrideWith(() => FakeSessions()),
          engineSettingsProvider.overrideWith(_NoEngineSettings.new),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
          agentChatProvider.overrideWith(() => controller),
          settingsProvider.overrideWith(() => TestSettings()),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const AgentChatScreen(),
      ),
    );
    await pumpFrames(tester);

    final capsule = find.byType(AgentPermissionRow);
    expect(capsule, findsNothing);
    await tester.tap(find.byType(AttachButton));
    await pumpFrames(tester);
    expect(capsule, findsOneWidget);
    expect(find.descendant(of: capsule, matching: find.text('默认')), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-mode-quick-reset')), findsNothing);

    controller.emit(_liveView('claude', mode: 'bypassPermissions'));
    await pumpFrames(tester);
    expect(find.descendant(of: capsule, matching: find.text('跳过权限')), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-mode-quick-reset')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('agent-mode-quick-reset')));
    await pumpFrames(tester);
    expect(controller.setModeCalls, ['default']);
    expect(find.byKey(const ValueKey('agent-mode-quick-reset')), findsNothing);
  });

  testWidgets('permission rows show the Host reload hint and separate Full Access on a phone', (tester) async {
    usePhoneView(tester);
    final view = _liveView('sample').withCapabilities(
      AgentSessionCapabilities.fromJson({
        'modes': {
          'current': 'default',
          'options': [
            {'id': 'default', 'label': 'Default'},
            {'id': 'full-access', 'label': 'Full Access', 'reload': true},
          ],
        },
      }),
    );
    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentChatProvider.overrideWith(() => _ScriptedAgentChat(view)),
        ],
        Builder(
          builder: (context) => Scaffold(
            body: FilledButton(onPressed: () => unawaited(showAgentModeSheet(context)), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await pumpFrames(tester);
    final line = find.byKey(const ValueKey('agent-full-access-divider'));
    expect(tester.getCenter(line).dy, greaterThan(tester.getCenter(find.text('Default')).dy));
    expect(tester.getCenter(line).dy, lessThan(tester.getCenter(find.text('Full Access')).dy));
    expect(find.text('↻ 重载'), findsOneWidget);
  });

  testWidgets(
    '_ModeSheet shows inline error on failure, auto-closes on success, and uses the same native hints on all devices',
    (tester) async {
      usePhoneView(tester);
      debugDesktop = false;

      final codexController = _ScriptedAgentChat(
        _liveView('codex', mode: 'full-access'),
        setModeError: 'agent refused mode switch',
      );
      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
            agentBackendsProvider.overrideWith((ref) async => null),
            agentChatProvider.overrideWith(() => codexController),
            riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
          ],
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(onPressed: () => unawaited(showAgentModeSheet(context)), child: const Text('open')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await pumpFrames(tester);

      expect(find.text('手机无沙箱，运行命令仍会询问；免确认请选「完全访问」'), findsNothing);
      expect(find.byKey(const ValueKey('agent-mode-synthetic-note')), findsNothing);

      await tester.tap(find.text('只读'));
      await pumpFrames(tester);
      expect(find.byKey(const ValueKey('agent-mode-error')), findsOneWidget);
      expect(find.text('agent refused mode switch'), findsOneWidget);

      codexController.setModeError = null;
      await tester.tap(find.text('只读'));
      await pumpFrames(tester);
      expect(find.byKey(const ValueKey('agent-mode-error')), findsNothing);
      expect(find.text('手机无沙箱，运行命令仍会询问；免确认请选「完全访问」'), findsNothing);
      expect(codexController.setModeCalls, ['read-only', 'read-only']);
    },
  );

  testWidgets('_ModeSheet clarifies asleep-chat scope and confirms risky default save', (tester) async {
    usePhoneView(tester);
    const host = HostRef.ssh('pc-asleep-ui');
    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-asleep-ui.claude': jsonEncode({'mode': 'default'}),
    });
    final asleepController = _ScriptedAgentChat(
      AgentChatView(
        backendId: 'claude',
        saved: (sessionId: 's-sleep', cwd: '/work', title: 'Asleep'),
        pendingMode: 'bypassPermissions',
      ),
    );
    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(host)),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentFeaturesProvider('claude').overrideWithValue(
            const AgentFeatures({
              'defaultModes': ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
            }),
          ),
          agentChatProvider.overrideWith(() => asleepController),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => unawaited(showAgentModeSheet(context)),
                child: const Text('open-asleep'),
              ),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    await tester.tap(find.text('open-asleep'));
    await pumpFrames(tester);

    expect(find.byKey(const ValueKey('agent-mode-asleep-hint')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('agent-mode-set-default')));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('risk-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('risk-confirm')));
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.text('open-asleep')));
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'bypassPermissions');
  });

  testWidgets('AgentConversationPanel displays and opens mode sheet on new and asleep chats', (tester) async {
    usePhoneView(tester);
    final asleepController = _ScriptedAgentChat(
      AgentChatView(
        backendId: 'claude',
        saved: (sessionId: 's-sleep', cwd: '/work', title: 'Asleep chat'),
        pendingMode: 'plan',
      ),
    );

    await tester.pumpWidget(
      testApp(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentFeaturesProvider('claude').overrideWithValue(
            const AgentFeatures({
              'defaultModes': ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
            }),
          ),
          agentChatProvider.overrideWith(() => asleepController),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const Scaffold(body: AgentConversationPanel()),
      ),
    );
    await pumpFrames(tester);

    final modeRow = find.byKey(const ValueKey('agent-overview-mode'));
    expect(modeRow, findsOneWidget);
    expect(find.descendant(of: modeRow, matching: find.text('计划模式')), findsOneWidget);
    await tester.tap(modeRow);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('agent-mode-asleep-hint')), findsOneWidget);

    await tester.tap(find.text('计划模式').last);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('agent-mode-asleep-hint')), findsNothing);
    expect(asleepController.setModeCalls, isEmpty);
  });

  for (final (installed, enabled) in [(true, true), (true, false), (false, false)]) {
    testWidgets('OpenCode availability is independent from installation, installed=$installed enabled=$enabled', (
      tester,
    ) async {
      usePhoneView(tester);
      final actions = _RecordedRemoval();
      final snapshot = AgentBackendsSnapshot.fromJson({
        'backends': [
          {
            'id': 'opencode',
            'label': 'OpenCode',
            'kind': 'acp',
            'installed': installed,
            if (!installed) 'install': {'kind': 'npm-global', 'version': 'latest'},
            if (!installed) 'verifiedVersion': '1.19.6',
            if (!installed) 'versioned': true,
            'enabled': enabled,
            'features': {'logout': 'provider', 'loginHint': 'opencode auth login'},
          },
        ],
      });
      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('computer'))),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
            agentBackendsProvider.overrideWith((ref) async => snapshot),
            modelChannelsProvider.overrideWith((ref) async => null),
            agentApiKeysProvider.overrideWith((ref, id) async => null),
            agentInventoryProvider.overrideWith((ref, id) async => null),
            agentBackendChoiceProvider.overrideWith(() => _FixedChoice('codex')),
            agentInstallsProvider.overrideWith(() => actions),
          ],
          const AgentSettingsPage(backendId: 'opencode'),
        ),
      );
      await pumpFrames(tester);
      expect(find.byKey(const ValueKey('agent-logout')), enabled ? findsOneWidget : findsNothing);
      if (!installed) {
        expect(find.text('安装最新版'), findsOneWidget);
        expect(find.byKey(const ValueKey('agent-install-verified')), findsOneWidget);
        expect(find.text('1.19.6'), findsOneWidget);
        expect(find.byKey(const ValueKey('agent-install-version')), findsOneWidget);
        final verified = find.byKey(const ValueKey('agent-install-verified'));
        await tester.ensureVisible(verified);
        await pumpFrames(tester);
        await tester.tap(verified);
        await pumpFrames(tester);
        expect(find.text('安装已验证版本 · OpenCode'), findsOneWidget);
        expect(actions.calls, isEmpty);
        await tester.tap(find.text('确认'));
        await pumpFrames(tester);
        expect(actions.calls, ['opencode/1.19.6/false/true']);
        actions.calls.clear();
      }
      final toggle = find.byKey(const ValueKey('agent-external-toggle'));
      await tester.scrollUntilVisible(toggle, 220);
      await pumpFrames(tester);
      expect(find.byKey(const ValueKey('agent-uninstall')), findsNothing);
      await tester.tap(toggle);
      await pumpFrames(tester);
      expect(actions.calls, ['opencode/${!enabled}']);
    });
  }

  for (final id in ['dsh', 'dsh']) {
    testWidgets('$id opens its own tab in shared model channels from Agent settings', (tester) async {
      usePhoneView(tester);
      SharedPreferences.setMockInitialValues({});
      final backend = AgentBackendInfo(
        id: id,
        label: 'DSH',
        installed: true,
        acp: id == 'dsh',
        settingsPage: id == 'dsh' ? 'providers' : null,
      );
      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('pc-settings'))),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
            agentBackendsProvider.overrideWith((ref) async => AgentBackendsSnapshot(backends: [backend], live: [])),
            agentBackendChoiceProvider.overrideWith(() => _FixedChoice(id)),
            agentInventoryProvider.overrideWith((ref, id) async => null),
            modelChannelsProvider.overrideWith(
              (ref) async => ModelChannels(
                targets: [ModelChannelTarget(backend: id, label: 'DSH', installed: true)],
              ),
            ),
          ],
          AgentSettingsPage(backendId: id),
        ),
      );
      await pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('agent-settings-channels')));
      await pumpFrames(tester);
      expect(tester.widget<ModelChannelsPage>(find.byType(ModelChannelsPage)).backendId, id);
      expect(find.byKey(const ValueKey('channel-official')), findsOneWidget);
    });
  }

  for (final (id, label, target) in [
    ('claude', 'Claude Agent', 'Claude Agent SDK'),
    ('dsh', 'DSH', '@deepseek-ai/dsh'),
  ]) {
    testWidgets('$id uninstall requires confirmation for the component on this Host', (tester) async {
      usePhoneView(tester);
      final removal = _RecordedRemoval();
      const host = HostRef.ssh('pc-settings-risk');
      SharedPreferences.setMockInitialValues({
        'agent_defaults.ssh.pc-settings-risk.claude': jsonEncode({'mode': 'default'}),
      });
      final snapshot = AgentBackendsSnapshot(
        backends: [
          AgentBackendInfo(
            id: id,
            settingsPage: id == 'dsh' ? 'providers' : null,
            label: label,
            acp: false,
            installed: true,
            uninstallTarget: target,
            auth: 'ok',
            version: '2.1.0',
          ),
        ],
        live: [],
      );

      await tester.pumpWidget(
        testApp(
          overrides: [
            activeHostProvider.overrideWith(() => _FixedHost(host)),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
            agentBackendsProvider.overrideWith((ref) async => snapshot),
            modelChannelsProvider.overrideWith((ref) async => null),
            agentApiKeysProvider.overrideWith((ref, id) async => null),
            agentInventoryProvider.overrideWith((ref, id) async => null),
            agentBackendChoiceProvider.overrideWith(() => _FixedChoice(id)),
            agentInstallsProvider.overrideWith(() => removal),
          ],
          AgentSettingsPage(backendId: id),
        ),
      );
      await pumpFrames(tester);

      final button = find.byKey(const ValueKey('agent-uninstall'));
      await tester.ensureVisible(button);
      await pumpFrames(tester);
      await tester.tap(button);
      await pumpFrames(tester);
      expect(find.textContaining(target).last, findsOneWidget);
      expect(find.textContaining('保留对话记录'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await pumpFrames(tester);
      expect(removal.calls, isEmpty);
      await tester.tap(button);
      await pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('agent-uninstall-confirm')));
      await pumpFrames(tester);
      expect(removal.calls, ['$id/$target']);
      expect(find.text('已卸载「$label」'), findsOneWidget);
    });
  }

  testWidgets('AgentSettingsPage requires RiskNotices.fullAccess before saving bypass default', (tester) async {
    usePhoneView(tester);
    const host = HostRef.ssh('pc-settings-risk');
    SharedPreferences.setMockInitialValues({
      'agent_defaults.ssh.pc-settings-risk.claude': jsonEncode({'mode': 'default'}),
    });
    const snapshot = AgentBackendsSnapshot(
      backends: [
        AgentBackendInfo(
          id: 'claude',
          features: AgentFeatures({
            'defaultModes': ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
          }),
          label: 'Claude Agent',
          acp: false,
          installed: true,
          auth: 'ok',
          version: '2.1.0',
        ),
      ],
      live: [],
    );

    await tester.pumpWidget(
      testApp(
        hostPreferences: {
          'defaults': {
            'claude': {'mode': 'default'},
          },
        },
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(host)),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
          agentBackendsProvider.overrideWith((ref) async => snapshot),
          modelChannelsProvider.overrideWith((ref) async => null),
          agentApiKeysProvider.overrideWith((ref, id) async => null),
          agentInventoryProvider.overrideWith((ref, id) async => null),
          agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
          riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
        ],
        const AgentSettingsPage(backendId: 'claude'),
      ),
    );
    await pumpFrames(tester);

    await tester.scrollUntilVisible(find.text('权限模式'), 200);
    await tester.tap(find.text('权限模式'));
    await pumpFrames(tester);

    await tester.tap(find.text('跳过权限'));
    await pumpFrames(tester);

    expect(find.byKey(const ValueKey('risk-confirm')), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(AgentSettingsPage)));
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'default');

    await tester.tap(find.byKey(const ValueKey('risk-confirm')));
    await pumpFrames(tester);
    expect(container.read(agentChatDefaultsProvider('claude')).mode, 'bypassPermissions');
  });
}
