import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/state/mobile_runtime.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/mobile_connectors.dart';
import 'package:dsh_app/ui/plugins/mobile_connectors_card.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/agent_mcp_access.dart';
import 'package:dsh_app/state/primary_agent.dart';
import 'package:dsh_app/state/host_projection.dart';
import 'package:dsh_app/ui/plugins/mcp/agent_mcp_access_card.dart';
import 'package:dsh_app/ui/remote/primary_agent_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../plugins/support/fake_plugin_host.dart';

const _agents = [KnownAgent(id: 'codex', label: 'Codex'), KnownAgent(id: 'agy', label: 'Antigravity')];

class _Known extends KnownAgents {
  @override
  List<KnownAgent> build() => const [KnownAgent(id: 'dsh', label: 'DSH'), ..._agents];
}

class _CodexFirst extends KnownAgents {
  @override
  List<KnownAgent> build() => const [..._agents, KnownAgent(id: 'dsh', label: 'DSH')];
}

class _Runtime extends MobileRuntime {
  _Runtime() : super(AgentsAddress(uri: Uri.parse('http://127.0.0.1:1'), token: 'fixture'));
  final choices = <String>[];

  @override
  Future<void> focus(String id) async => choices.add(id);
}

class _Connectors extends MobileConnectors {
  @override
  Future<ConnectorMap> build() async => {
    'notion': (
      enabled: true,
      account: const ConnectorAccount(key: 'mcp:notion', copy: {}, display: {'phase': 'connected'}),
    ),
  };
}

class _Chat extends AgentChatController {
  final List<String> created = [];
  final List<String> opened = [];
  @override
  Future<void> resume(AgentSessionSummary summary) async => opened.add('${state.backendId}/${summary.id}');
  @override
  AgentChatView build() => AgentChatView(backendId: ref.watch(activeAgentBackendProvider) ?? '');
  @override
  Future<void> newChat() async => created.add(state.backendId);
}

void main() {
  test('system entries resume through the advertised session source after discovery', () async {
    SharedPreferences.setMockInitialValues({});
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    final chat = _Chat();
    final container = ProviderContainer(
      overrides: [
        ...pluginOverrides(fakeHost(client)),
        chatConnectionProvider.overrideWithValue(fakeHost(client)),
        agentBackendsProvider.overrideWith(
          (_) async => AgentBackendsSnapshot.fromJson({
            'backends': [
              {'id': 'another', 'installed': true},
              {
                'id': 'sample',
                'installed': true,
                'features': {'sessionSource': true},
              },
            ],
          }),
        ),
        agentChatProvider.overrideWith(() => chat),
      ],
    );
    addTearDown(container.dispose);
    container.listen(sessionEntryProvider, (_, _) {});
    final current = container.read(currentSessionProvider.notifier);
    current.select('obsolete');
    current.select('target');
    await container.pump();
    expect(chat.opened, ['sample/target']);
    current.select('target');
    await container.pump();
    expect(chat.opened, ['sample/target', 'sample/target']);
    current.select('stale');
    container.read(activeHostProvider.notifier).select(const HostRef.ssh('remote'));
    await container.pump();
    expect(chat.opened, ['sample/target', 'sample/target']);
    current.select('remote');
    await container.pump();
    expect(chat.opened.last, 'sample/remote');
  });

  testWidgets('official connector row opens account, uninstall and the same grant controls together', (tester) async {
    usePhoneView(tester);
    final carrier = FakePluginCarrier();
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    carrier.handlers['agentBackends/call'] = (args) => {
      'ok': true,
      'result': {'servers': []},
    };
    final row = AgentMcpAccess.fromJson({
      'name': 'official_notion',
      'source': 'official',
      'shareable': false,
      'version': 'v1',
      'agents': ['codex'],
      'available': true,
    });
    await tester.pumpWidget(
      testApp(
        Scaffold(body: ListView(children: const [AgentMcpAccessCard(includeOfficial: false), MobileConnectorsCard()])),
        brightness: Brightness.dark,
        overrides: [
          ...pluginOverrides(fakeHost(client)),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([row])),
          knownAgentsProvider.overrideWith(_Known.new),
          mobileConnectorsProvider.overrideWith(_Connectors.new),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Notion'), findsOneWidget);
    await tester.tap(find.text('Notion'));
    await pumpFrames(tester);
    expect(find.text('共享服务进程'), findsNothing);
    expect(find.text('卸载'), findsOneWidget);
    expect(find.text('DSH'), findsOneWidget);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(3));
    await tester.tap(find.byType(Switch).last);
    await pumpFrames(tester);
    expect(row.agents, {'codex'});
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await pumpFrames(tester);
    expect(carrier.argsOf('agentBackends/call').single['request'], {
      'op': 'mcp-access-set',
      'name': 'official_notion',
      'version': 'v1',
      'agents': ['agy', 'codex'],
      'shared': false,
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the picker preserves every distinct backend published by the registry', () {
    final choices = resolveAgentEngineOptions(
      known: const [
        KnownAgent(id: 'dsh', label: 'DSH'),
        KnownAgent(id: 'dsh', label: 'DSH CLI'),
        ..._agents,
      ],
    );
    expect(choices.map((option) => option.backendId), ['dsh', 'dsh', 'codex', 'agy']);
  });

  testWidgets('new chat selects the primary engine before resetting the conversation', (tester) async {
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    final chat = _Chat();
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Consumer(
            builder: (_, ref, _) {
              ref.watch(primaryAgentProvider);
              return TextButton(onPressed: () => startPrimaryChat(ref), child: const Text('Start'));
            },
          ),
        ),
        overrides: [
          ...pluginOverrides(fakeHost(client)),
          knownAgentsProvider.overrideWith(_Known.new),
          agentChatProvider.overrideWith(() => chat),
        ],
      ),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.text('Start')));
    await container.read(primaryAgentProvider.notifier).select('codex');
    await tester.tap(find.text('Start'));
    await pumpFrames(tester);
    expect(chat.created, ['codex']);
    expect(container.read(activeAgentBackendProvider), 'codex');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('a mobile host follows the first available agent when there is no saved choice', () async {
    SharedPreferences.setMockInitialValues({});
    final runtime = _Runtime();
    addTearDown(runtime.close);
    final container = ProviderContainer(
      overrides: [
        hostPreferencesProvider.overrideWith((ref) => {}),
        mobileRuntimeProvider.overrideWithValue(runtime),
        agentBackendsProvider.overrideWith((_) async => null),
        knownAgentsProvider.overrideWith(_CodexFirst.new),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(agentBackendChoiceProvider), isNull);
    expect(container.read(activeAgentBackendProvider), 'codex');
    await container.pump();
    expect(runtime.choices, isEmpty);
  });

  testWidgets('Android selects DSH through the same agent controller as Codex', (tester) async {
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    final runtime = _Runtime();
    addTearDown(runtime.close);
    final chat = _Chat();
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Consumer(
            builder: (_, ref, _) {
              ref.watch(primaryAgentProvider);
              return TextButton(onPressed: () => startPrimaryChat(ref), child: const Text('Start'));
            },
          ),
        ),
        overrides: [
          ...pluginOverrides(fakeHost(client)),
          mobileRuntimeProvider.overrideWithValue(runtime),
          knownAgentsProvider.overrideWith(_Known.new),
          agentChatProvider.overrideWith(() => chat),
        ],
      ),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.text('Start')));
    expect(container.read(activeAgentBackendProvider), 'dsh');
    await container.read(primaryAgentProvider.notifier).select('codex');
    await tester.tap(find.text('Start'));
    await pumpFrames(tester);
    expect(chat.created, ['codex']);
    expect(container.read(activeAgentBackendProvider), 'codex');
    await container.read(primaryAgentProvider.notifier).select('dsh');
    await tester.tap(find.text('Start'));
    await pumpFrames(tester);
    expect(chat.created, ['codex', 'dsh']);
    expect(runtime.choices, ['codex', 'dsh']);
    expect(container.read(activeAgentBackendProvider), 'dsh');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('MCP policy is available without servers, requires Allow confirmation and reloads by instance', (
    tester,
  ) async {
    usePhoneView(tester);
    final carrier = FakePluginCarrier();
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    carrier.handlers['agentBackends/call'] = (args) => {'ok': true, 'result': {}};
    final data = AgentMcpOverview.fromJson({
      'servers': [],
      'agentPolicy': 'ask',
      'reloads': [
        {'key': 'codex/a', 'instanceId': '1', 'backendId': 'codex', 'title': 'A', 'idle': true},
        {'key': 'codex/b', 'instanceId': '2', 'backendId': 'codex', 'title': 'B', 'idle': false},
      ],
    });
    await tester.pumpWidget(
      testApp(
        Scaffold(body: ListView(children: const [AgentMcpAccessCard()])),
        overrides: [
          ...pluginOverrides(fakeHost(client)),
          chatConnectionProvider.overrideWithValue(fakeHost(client)),
          agentMcpAccessProvider.overrideWith((ref) async => data),
          knownAgentsProvider.overrideWith(_Known.new),
        ],
      ),
    );
    await pumpFrames(tester);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await pumpFrames(tester);
    }

    expect(find.text('询问 · 逐次确认'), findsOneWidget);
    await tap('Agent 授权策略');
    await tap('允许 · 无需确认');
    await tap('取消');
    await tap('重新加载原生工具 · B');
    expect(carrier.argsOf('agentBackends/call'), isEmpty);
    await tap('Agent 授权策略');
    await tap('允许 · 无需确认');
    await tap('确认');
    await tap('重新加载原生工具 · A');
    await tap('确认');
    expect(carrier.argsOf('agentBackends/call').map((args) => args['request']), [
      {'op': 'mcp-policy-set', 'mode': 'allow'},
      {'op': 'mcp-reload', 'key': 'codex/a', 'instanceId': '1'},
    ]);
  });

  test('grants send only server identity, version, selected backends and connection choice', () async {
    final carrier = FakePluginCarrier();
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    carrier.handlers['agentBackends/call'] = (args) => {
      'ok': true,
      'result': {'servers': []},
    };
    final row = AgentMcpAccess.fromJson({'name': 'notes', 'source': 'host', 'version': 'v', 'agents': []});
    await saveAgentMcpAccess(client, row, {'codex', 'claude'}, true);
    expect(carrier.argsOf('agentBackends/call').single['request'], {
      'op': 'mcp-access-set',
      'name': 'notes',
      'version': 'v',
      'agents': ['claude', 'codex'],
      'shared': true,
    });
  });

  testWidgets('a pinned primary survives remount and can be cleared', (tester) async {
    usePhoneView(tester);
    final preferences = <String, dynamic>{};
    Future<void> show() async {
      await tester.pumpWidget(
        testApp(
          hostPreferences: preferences,
          Scaffold(
            body: PrimaryAgentRow(options: resolveAgentEngineOptions(known: _agents)),
          ),
          brightness: Brightness.dark,
        ),
      );
      await pumpFrames(tester);
    }

    await show();
    await tester.tap(find.text('默认主代理'));
    await pumpFrames(tester);
    await tester.tap(find.text('Codex'));
    await pumpFrames(tester);
    expect(preferences['defaultAgent'], 'codex');
    await tester.pumpWidget(const SizedBox.shrink());
    await show();
    expect(find.text('Codex'), findsOneWidget);
    await tester.tap(find.text('默认主代理'));
    await pumpFrames(tester);
    await tester.tap(find.text('沿用当前 Agent'));
    await pumpFrames(tester);
    expect(
      ProviderScope.containerOf(tester.element(find.byType(PrimaryAgentRow))).read(primaryAgentProvider).value,
      isNull,
    );
  });

  testWidgets('a connected official account offers per-agent grants without a second login or process switch', (
    tester,
  ) async {
    usePhoneView(tester);
    final carrier = FakePluginCarrier();
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    carrier.handlers['agentBackends/call'] = (args) => {
      'ok': true,
      'result': {'servers': []},
    };
    final row = AgentMcpAccess.fromJson({
      'name': 'official_notion',
      'source': 'official',
      'shareable': false,
      'version': 'v1',
      'agents': ['codex'],
      'available': true,
    });
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: SafeArea(child: AgentMcpAccessCard())),
        brightness: Brightness.dark,
        overrides: [
          ...pluginOverrides(fakeHost(client)),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([row])),
          knownAgentsProvider.overrideWith(_Known.new),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(find.text('Codex'), findsOneWidget);
    await tester.tap(find.text('Notion · 官方连接器'));
    await pumpFrames(tester);
    expect(find.text('共享服务进程'), findsNothing);
    expect(find.textContaining('共用当前账号'), findsOneWidget);
    expect(find.text('DSH'), findsOneWidget);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(3));
    await tester.tap(find.byType(Switch).last);
    await pumpFrames(tester);
    expect(row.agents, {'codex'});
    await tester.tap(find.text('保存'));
    await pumpFrames(tester);
    expect(carrier.argsOf('agentBackends/call').single['request'], {
      'op': 'mcp-access-set',
      'name': 'official_notion',
      'version': 'v1',
      'agents': ['agy', 'codex'],
      'shared': false,
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('managed chat installs retain their bundled connector marks', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: AgentMcpAccessCard()),
        overrides: [
          agentMcpAccessProvider.overrideWith(
            (ref) async => AgentMcpOverview([
              for (final name in ['xiaohongshu-mcp', 'weixin_search_mcp'])
                AgentMcpAccess.fromJson({
                  'name': name,
                  'source': 'host',
                  'version': 'v1',
                  'agents': ['agy'],
                }),
            ]),
          ),
          knownAgentsProvider.overrideWith(_Known.new),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('mcp-logo-xiaohongshu')), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp-logo-wechat')), findsOneWidget);
  });

  testWidgets('MCP access sheet shows the explicit audience and isolates edits until save', (tester) async {
    usePhoneView(tester);
    final row = AgentMcpAccess.fromJson({
      'name': 'rednote',
      'source': 'host',
      'version': 'v1',
      'agents': ['codex'],
      'available': true,
    });
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: SafeArea(child: AgentMcpAccessCard())),
        brightness: Brightness.dark,
        overrides: [
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([row])),
          knownAgentsProvider.overrideWith(_Known.new),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(find.text('Codex'), findsOneWidget);
    await tester.tap(find.text('rednote'));
    await pumpFrames(tester);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('共享服务进程'), findsOneWidget);
    await tester.tap(find.byType(Switch).at(1));
    await pumpFrames(tester);
    expect(row.agents, {'codex'});
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    expect(find.text('Codex'), findsOneWidget);
  });

  for (final tool in {'custom_tool': 'custom_tool', 'phone': '手机操控', 'web_search': '联网搜索'}.entries) {
    testWidgets('every installed engine can opt in to ${tool.key}', (tester) async {
      usePhoneView(tester);
      final server = AgentMcpAccess.fromJson({
        'source': 'builtin',
        'name': tool.key,
        'version': 'v1',
        'agents': [],
        'available': true,
      });
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: AgentMcpAccessCard()),
          overrides: [
            agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([server])),
            knownAgentsProvider.overrideWith(_Known.new),
          ],
        ),
      );
      await pumpFrames(tester);
      await tester.tap(find.text(tool.value));
      await pumpFrames(tester);
      for (final label in ['Codex', 'DSH', 'Antigravity']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byType(Switch), findsNWidgets(3));
      for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
        expect(toggle.value, isFalse);
        expect(toggle.onChanged, isNotNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
