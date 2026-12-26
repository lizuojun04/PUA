import 'package:dsh_app/desktop/ui/agent_order.dart';
import 'package:dsh_app/desktop/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_sidebar.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/agent_live_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/remote/agent_settings_page.dart';
import 'package:dsh_app/ui/remote/agents_page.dart';
import 'package:dsh_app/ui/remote/primary_agent_row.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_app/ui/shell/drawer/drawer_filter_bar.dart';
import 'package:dsh_app/ui/shell/session_search_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../plugins/support/fake_plugin_host.dart' show FakeMuxLink, FakePluginCarrier;
import '../shell/adaptive/support.dart';
import 'support.dart';

const _allInstalledWithAcpDsh = [
  AgentBackendInfo(id: 'acp:dsh', label: 'DSH', acp: true, installed: true, auth: 'ok', version: '0.3.0-rc.1'),
  AgentBackendInfo(id: 'claude', label: 'Claude Code', acp: false, installed: true, auth: 'ok', version: '2.1.346'),
  AgentBackendInfo(id: 'codex', label: 'Codex', acp: false, installed: true, auth: 'ok', version: '0.177.4'),
  AgentBackendInfo(id: 'acp:agy', label: 'Antigravity', acp: true, installed: true, auth: 'ok', version: '1.4.0'),
];

const _knownWithAcpDsh = [
  KnownAgent(id: 'acp:dsh', label: 'DSH'),
  KnownAgent(id: 'claude', label: 'Claude Code'),
  KnownAgent(id: 'codex', label: 'Codex'),
  KnownAgent(id: 'acp:agy', label: 'Antigravity'),
];

class _SessionCarrier extends FakePluginCarrier {
  final catalog = _SessionLink();

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => catalog;
}

class _SessionLink extends FakeMuxLink {
  final watches = <String>[];
  final cancelled = <String>[];
  late DshMuxFrameHandler frames;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    frames = onFrame;
    super.start(onFrame: onFrame, onLost: onLost);
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint != agentBackendsWatchEndpoint) return super.open(streamId, endpoint, payload);
    if (payload['args'] case {'request': {'hostState': true}}) {
      frames({
        'type': 'item',
        'streamId': streamId,
        'value': {
          'op': 'host-state',
          'live': [],
          'preferences': {'pins': [], 'recent': [], 'groups': {}},
        },
      });
      return;
    }
    expect(payload['args'], {
      'request': {'catalog': 'acp:agy'},
    });
    watches.add(streamId);
  }

  @override
  void cancel(String streamId) => cancelled.add(streamId);

  void send(int index, Map<String, Object?> frame) {
    frames({'type': 'item', 'streamId': watches[index], 'value': frame});
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<ProviderContainer> _pumpDesktop(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  DesktopLayout layout = const DesktopLayout(loaded: true, sidebarWidth: 256),
  bool firstRunDone = true,
  List<AgentBackendInfo> agents = _allInstalledWithAcpDsh,
  ModelChannels? channels,
  List<KnownAgent> knownAgents = _knownWithAcpDsh,
  List<AgentLiveSession> liveAgents = const [],
  List<Override> extra = const [],
}) async {
  useDesktop(tester, size);
  mockClipboard(tester);
  await tester.pumpWidget(
    desktopApp(
      overrides: [
        ...desktopOverrides(
          layout: layout,
          firstRunDone: firstRunDone,
          agents: agents,
          channels: channels,
          knownAgents: knownAgents,
          liveAgents: liveAgents,
        ),
        ...extra,
      ],
    ),
  );
  await _settle(tester);
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
}

void main() {
  setUpAll(loadDesktopFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  testWidgets('desktop drag reorders agent rows without activating them', (tester) async {
    final c = await _pumpDesktop(tester);
    final before = c.read(activeAgentBackendProvider);
    final first = find.byKey(const ValueKey('desktop-agent-row-acp:dsh'));
    final last = find.byKey(const ValueKey('desktop-agent-row-acp:agy'));
    final dest = tester.getCenter(first);
    final mouse = await tester.startGesture(tester.getCenter(last), kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(-20, 0));
    await tester.pump();
    await mouse.moveTo(dest);
    await tester.pump();
    await mouse.up();
    await _settle(tester);
    expect(c.read(desktopAgentOrder).first, 'acp:agy');
    expect(c.read(activeAgentBackendProvider), before);
    c.invalidate(desktopAgentOrder);
    await _settle(tester);
    expect(c.read(desktopAgentOrder).first, 'acp:agy');
  });

  testWidgets('each agent has its own route and opening another channel keeps the current chat', (tester) async {
    const agents = [
      AgentBackendInfo(id: 'codex', label: 'Codex', acp: false, installed: true, oauth: 'ok'),
      AgentBackendInfo(
        id: 'dsh',
        label: 'DSH',
        acp: false,
        installed: true,
        activeChannel: AgentActiveChannelSummary(id: 'test', name: 'infini'),
      ),
      AgentBackendInfo(id: 'acp:agy', label: 'Antigravity', acp: true, installed: true, auth: 'missing'),
    ];
    final container = await _pumpDesktop(
      tester,
      agents: agents,
      knownAgents: knownAgentsFromBackends(agents),
      layout: const DesktopLayout(loaded: true, sidebarWidth: DesktopLayout.minWidth),
      channels: const ModelChannels(
        targets: [
          ModelChannelTarget(backend: 'dsh', label: 'DSH', installed: true),
          ModelChannelTarget(backend: 'codex', label: 'Codex', installed: true),
        ],
      ),
    );
    Finder row(String id) => find.byKey(ValueKey('desktop-agent-row-$id'));
    Finder route(String id) => find.byKey(ValueKey('agent-route-$id'));
    final l10n = tester.element(row('codex')).l10n;
    final labels = [l10n.channelOfficial, 'infini · ${l10n.channelTransportGateway}', l10n.agentSignInMissing];
    double y = 0;
    for (final (i, agent) in agents.indexed) {
      final rect = tester.getRect(row(agent.id));
      expect(rect.top, greaterThanOrEqualTo(y));
      y = rect.bottom;
      final control = tester.getRect(route(agent.id));
      expect(control.center.dy, closeTo(rect.center.dy, 1));
      expect(control.right, closeTo(rect.right - 4, 1));
      expect(find.descendant(of: route(agent.id), matching: find.text(labels[i])), findsOneWidget);
    }
    await tester.tap(find.descendant(of: row('codex'), matching: find.text('Codex')));
    await _settle(tester);
    await tester.tap(route('dsh'));
    await _settle(tester);
    expect(find.text(l10n.channelSheetTitleOf('DSH')), findsOneWidget);
    expect(container.read(activeAgentBackendProvider), 'codex');
    expect(tester.takeException(), isNull);
  });

  testWidgets('many agents scroll independently of history in a short sidebar', (tester) async {
    final agents = List.generate(
      14,
      (i) => AgentBackendInfo(
        id: 'acp:custom-$i',
        label: 'Custom engine with a long name $i',
        acp: true,
        installed: true,
        activeChannel: const AgentActiveChannelSummary(id: 'c', name: 'A long model channel'),
      ),
    );
    await _pumpDesktop(
      tester,
      size: const Size(1000, 600),
      agents: agents,
      layout: const DesktopLayout(loaded: true, sidebarWidth: DesktopLayout.minWidth),
      knownAgents: knownAgentsFromBackends(agents),
    );
    final list = find.descendant(of: find.byType(DesktopAgentSwitcher), matching: find.byType(ReorderableListView));
    final history = find.byKey(const ValueKey('desktop-sidebar-switcher-divider'));
    final edge = tester.getTopLeft(history);
    await tester.drag(list, const Offset(0, -500));
    await _settle(tester);
    expect(find.byKey(const ValueKey('desktop-agent-row-acp:custom-13')).hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(history), edge);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop detail panel can grow and shrink independently of sidebar', (tester) async {
    final c = await _pumpDesktop(tester, size: const Size(1600, 900));
    final edge = find.byKey(const ValueKey('desktop-panel-resize'));
    final old = tester.getCenter(edge);
    final sidebar = c.read(desktopLayoutProvider).sidebarWidth;
    await tester.drag(edge, const Offset(-120, 0), kind: PointerDeviceKind.mouse);
    await _settle(tester);
    expect(tester.getCenter(edge).dx, lessThan(old.dx - 80));
    expect(c.read(desktopLayoutProvider).sidebarWidth, sidebar);
    expect(
      (await SharedPreferences.getInstance()).getDouble(DesktopLayoutController.panelKey),
      c.read(desktopLayoutProvider).panelWidth,
    );
    await tester.drag(edge, const Offset(240, 0), kind: PointerDeviceKind.mouse);
    await _settle(tester);
    expect(tester.getCenter(edge).dx, greaterThan(old.dx));
  });

  testWidgets('desktop sidebar dedupes acp:dsh and switches agents in 1 click at 256px', (tester) async {
    final container = await _pumpDesktop(
      tester,
      liveAgents: const [
        AgentLiveSession(key: 'claude/c1', backendId: 'claude', sessionId: 'c1', cwd: '/work', status: 'running'),
      ],
    );

    final switcher = find.byType(DesktopAgentSwitcher);
    expect(switcher, findsOneWidget);
    expect(find.descendant(of: switcher, matching: find.text('DSH')), findsOneWidget);
    expect(find.descendant(of: switcher, matching: find.text('Claude Code')), findsOneWidget);
    expect(find.descendant(of: switcher, matching: find.text('Codex')), findsOneWidget);
    expect(find.descendant(of: switcher, matching: find.text('Antigravity')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('desktop-agent-row-claude')), matching: find.byType(StatusDot)),
      findsOneWidget,
    );
    final sidebarRight = tester.getBottomRight(find.byType(DesktopSidebar)).dx;
    expect(
      tester.getBottomRight(find.byKey(const ValueKey('desktop-agent-row-acp:agy'))).dx,
      lessThanOrEqualTo(sidebarRight),
    );
    expect(find.byType(DrawerFilterBar), findsNothing);

    container.read(desktopSectionProvider.notifier).show(DesktopSection.hive);
    await _settle(tester);
    expect(container.read(desktopSectionProvider), DesktopSection.hive);

    await tester.tap(find.byKey(const ValueKey('desktop-agent-row-acp:agy')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:agy');
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(find.byType(DrawerFilterBar), findsNothing);

    container.read(desktopSectionProvider.notifier).show(DesktopSection.hive);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('desktop-agent-row-acp:agy')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:agy');
    expect(container.read(desktopSectionProvider), DesktopSection.chat);

    container.read(desktopSectionProvider.notifier).show(DesktopSection.devices);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('desktop-agent-row-acp:dsh')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:dsh');
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(find.byType(DrawerFilterBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar populates from agentBackendsProvider on startup without visiting AgentsPage', (
    tester,
  ) async {
    await _pumpDesktop(tester, knownAgents: const []);

    final switcher = find.byType(DesktopAgentSwitcher);
    expect(find.descendant(of: switcher, matching: find.text('DSH')), findsOneWidget);
    expect(find.descendant(of: switcher, matching: find.text('Claude Code')), findsOneWidget);
    expect(find.descendant(of: switcher, matching: find.text('Antigravity')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active host without native DSH routes single DSH entry to acp:dsh', (tester) async {
    useDesktop(tester, const Size(1000, 700));
    final noDshConn = HostConnection(
      client: fakeConnection.client,
      isLocal: false,
      kind: HostKind.computer,
      hasDsh: false,
    );
    var switcherShown = 0;
    var pageShown = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(noDshConn)),
          knownAgentsProvider.overrideWith(() => _FixedKnown(_knownWithAcpDsh)),
          agentBackendsProvider.overrideWith(
            (ref) async => const AgentBackendsSnapshot(backends: _allInstalledWithAcpDsh, live: []),
          ),
          agentLiveProvider.overrideWith((ref) async => const []),
          agentHostSettingsProvider.overrideWith((ref) async => null),
          modelChannelsProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(width: 256, child: DesktopAgentSwitcher(onChatShown: () => switcherShown++)),
                Expanded(child: AgentsPage(onSelected: () => pageShown++)),
              ],
            ),
          ),
        ),
      ),
    );
    await _settle(tester);

    final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    final switcher = find.byType(DesktopAgentSwitcher);
    final page = find.byType(AgentsPage);
    expect(find.descendant(of: switcher, matching: find.text('DSH')), findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('DSH')), findsNWidgets(2));
    expect(find.byKey(const ValueKey('agent-use-dsh')), findsNothing);
    expect(container.read(activeAgentBackendProvider), 'acp:dsh');

    await tester.tap(find.byKey(const ValueKey('desktop-agent-row-acp:dsh')));
    await _settle(tester);
    expect(container.read(activeAgentBackendProvider), 'acp:dsh');
    expect(switcherShown, 1);

    await tester.tap(find.byKey(const ValueKey('agent-use-claude')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'claude');
    expect(pageShown, 1);

    await tester.tap(find.byKey(const ValueKey('agent-use-acp:dsh')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:dsh');
    expect(pageShown, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AgentsPage dedupes acp:dsh, switches in 1 click without drilling in, and row tap opens settings', (
    tester,
  ) async {
    final container = await _pumpDesktop(tester, extra: [agentApiKeysProvider.overrideWith((ref, id) async => null)]);
    container.read(desktopSectionProvider.notifier).show(DesktopSection.agents);
    await _settle(tester);

    final page = find.byType(AgentsPage);
    expect(page, findsOneWidget);
    final primary = find.byType(PrimaryAgentRow);
    expect(find.descendant(of: primary, matching: find.text('DSH')), findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('DSH')), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('agent-use-acp:agy')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:agy');
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(find.byType(AgentSettingsPage), findsNothing);

    container.read(desktopSectionProvider.notifier).show(DesktopSection.agents);
    await _settle(tester);
    expect(find.descendant(of: primary, matching: find.text('Antigravity')), findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('DSH')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('agent-use-acp:dsh')));
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:dsh');
    expect(container.read(desktopSectionProvider), DesktopSection.chat);

    container.read(desktopSectionProvider.notifier).show(DesktopSection.agents);
    await _settle(tester);
    await tester.tap(find.descendant(of: page, matching: find.text('Claude Code')));
    await _settle(tester);
    expect(find.byType(AgentSettingsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DesktopFirstRun filters duplicate acp:dsh when native DSH is installed', (tester) async {
    await _pumpDesktop(tester, firstRunDone: false);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.byType(DesktopFirstRun), findsOneWidget);
    expect(find.descendant(of: find.byType(DesktopFirstRun), matching: find.text('DSH')), findsOneWidget);
    expect(find.descendant(of: find.byType(DesktopFirstRun), matching: find.text('Claude Code')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AgentSessionDrawerList recovers from aborted load instead of sticking on skeleton', (tester) async {
    final carrier = _SessionCarrier();
    final catalog = carrier.catalog;
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final conn = HostConnection(client: client, isLocal: false, kind: HostKind.computer, hostId: 'pc-skeleton-test');
    final showList = ValueNotifier(true);
    addTearDown(showList.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeHostProvider.overrideWith(() => _FixedHost(const HostRef.computer('pc-skeleton-test'))),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(conn)),
          activeAgentBackendProvider.overrideWithValue('acp:agy'),
          agentBackendsProvider.overrideWith(
            (ref) async => const AgentBackendsSnapshot(backends: _allInstalledWithAcpDsh, live: []),
          ),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: showList,
              builder: (_, visible, _) => visible ? AgentSessionDrawerList(onClose: () {}) : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(catalog.watches, hasLength(1));
    expect(find.byType(AgentSessionSkeleton), findsOneWidget);

    showList.value = false;
    await tester.pump();
    await tester.pump();

    showList.value = true;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(catalog.watches, hasLength(2));
    expect(catalog.cancelled, contains(catalog.watches.first));
    catalog.send(1, {'error': 'Session list unavailable'});
    await tester.pump();
    expect(find.byType(AgentSessionSkeleton), findsNothing);
    final rows = [
      {
        'id': 'sess-recovered',
        'title': 'Recovered session',
        'cwd': '/work/pua',
        'updatedAt': desktopNow.millisecondsSinceEpoch,
      },
    ];
    catalog.send(1, {'sessions': rows});
    await tester.pump();
    expect(find.text('Recovered session'), findsOneWidget);
    catalog.send(1, {'error': 'Session list unavailable'});
    catalog.send(0, {'sessions': []});
    await tester.pump();
    expect(find.text('Recovered session'), findsOneWidget);
    catalog.send(1, {
      'sessions': [
        ...rows,
        {'id': 'second', 'title': 'Another session', 'cwd': '/work/pua'},
      ],
    });
    await tester.pump();
    expect(find.text('Another session'), findsOneWidget);
    expect(catalog.watches, hasLength(2));
    catalog.frames({'type': 'end', 'streamId': catalog.watches.last});
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(catalog.watches, hasLength(3));
    expect(find.text('Recovered session'), findsOneWidget);
    catalog.send(2, {'sessions': rows});
    await tester.pumpAndSettle();
    expect(find.text('Another session'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+, does not stack duplicate SettingsScreen and shortcuts stay inert during first run', (
    tester,
  ) async {
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _settle(tester);
    }

    final container = await _pumpDesktop(tester, firstRunDone: false);
    await ctrl(LogicalKeyboardKey.comma);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.byType(DesktopFirstRun), findsOneWidget);

    await container.read(desktopFirstRunDoneProvider.notifier).finish();
    await _settle(tester);
    expect(find.byType(DesktopSidebar), findsOneWidget);

    await ctrl(LogicalKeyboardKey.comma);
    expect(find.byType(SettingsScreen), findsOneWidget);
    await ctrl(LogicalKeyboardKey.comma);
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+K resurfaces open search from another tab and a result resumes on the selected agent', (
    tester,
  ) async {
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _settle(tester);
    }

    final container = await _pumpDesktop(
      tester,
      extra: [
        agentSessionsProvider(null).overrideWithBuild(
          (_, _) => const AgentSessionsState(
            loaded: true,
            sessions: [AgentSessionSummary(id: 'agent-result', title: '修复登录重复提交', cwd: '/repo')],
          ),
        ),
      ],
    );
    await container.read(agentBackendChoiceProvider.notifier).select('acp:agy');
    await _settle(tester);
    expect(container.read(agentBackendChoiceProvider), 'acp:agy');
    expect(container.read(currentSessionProvider), 's1');

    await ctrl(LogicalKeyboardKey.keyK);
    expect(find.byType(SessionSearchPage), findsOneWidget);

    container.read(desktopSectionProvider.notifier).show(DesktopSection.hive);
    await _settle(tester);
    expect(container.read(desktopSectionProvider), DesktopSection.hive);

    await ctrl(LogicalKeyboardKey.keyK);
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(find.byType(SessionSearchPage), findsOneWidget);

    await tester.enterText(find.descendant(of: find.byType(SessionSearchPage), matching: find.byType(TextField)), '修复');
    await _settle(tester);
    await tester.tap(
      find.descendant(of: find.byType(SessionSearchPage), matching: find.text('修复登录重复提交', findRichText: true)),
    );
    await _settle(tester);
    expect(find.byType(SessionSearchPage), findsNothing);
    expect(container.read(agentBackendChoiceProvider), 'acp:agy');
    expect(container.read(agentChatProvider).sessionId, 'agent-result');
    expect(container.read(currentSessionProvider), 's1');
    expect(container.read(desktopSectionProvider), DesktopSection.chat);
    expect(tester.takeException(), isNull);
  });
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this.host);
  final HostRef host;

  @override
  HostRef build() => host;
}

class _FixedKnown extends KnownAgents {
  _FixedKnown(this.items);
  final List<KnownAgent> items;

  @override
  List<KnownAgent> build() => items;
}
