import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/agent_mcp_access.dart';
import 'package:dsh_app/state/mobile_runtime.dart';
import 'package:dsh_app/ui/plugins/mcp/agent_mcp_access_card.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../plugins/support/fake_plugin_host.dart';

class _Known extends KnownAgents {
  @override
  List<KnownAgent> build() => const [KnownAgent(id: 'agy', label: 'Antigravity')];
}

class _Runtime implements MobileRuntime {
  final calls = <Map<String, Object?>>[];
  final launch = {
    'command': '/root/workspace/xiaohongshu-mcp/bin/xiaohongshu-mcp',
    'cwd': '/root/workspace/xiaohongshu-mcp',
    'args': ['-port', '127.0.0.1:18060'],
    'env': {'XHS_BROWSER_BIN': '/opt/chrome=example/chrome'},
  };
  var status = 'online';
  @override
  Future<Map<String, dynamic>> request(String action, [Map<String, Object?> args = const {}]) async {
    expect(action, 'mcp-service');
    calls.add(args);
    if (!args.containsKey('launch')) return {'enabled': false, 'online': true, ...launch};
    return {'enabled': args['launch'] != null, 'status': status, 'count': 20};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('existing loopback service requires confirmation and can be tested, retried and disabled', (
    tester,
  ) async {
    usePhoneView(tester);
    final runtime = _Runtime();
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    const target = {'name': 'xiaohongshu-mcp', 'revision': 'r'};
    final row = AgentMcpAccess.fromJson({
      ...target,
      'source': 'mobile',
      'version': 'v',
      'available': true,
      'agents': ['agy'],
      'localHttp': true,
    });
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: SafeArea(child: AgentMcpAccessCard())),
        brightness: Brightness.dark,
        overrides: [
          ...pluginOverrides(fakeHost(client)),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([row])),
          knownAgentsProvider.overrideWith(_Known.new),
          mobileRuntimeProvider.overrideWithValue(runtime),
        ],
      ),
    );
    await pumpFrames(tester);
    Future<void> tap(String label) async {
      final finder = find.text(label).last;
      if (find.text(label).evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          find.text(label),
          label == "自动启动" ? -240 : 240,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(finder);
      await pumpFrames(tester);
      await tester.tap(finder);
      await pumpFrames(tester);
    }

    await tap('xiaohongshu-mcp');
    await tap('本机服务托管');
    expect(find.text('检测到端口正在监听'), findsOneWidget);
    await tap('自动启动');
    expect(runtime.calls, [target]);
    expect(find.byType(TextField), findsNWidgets(4));
    runtime.status = 'mcp-offline';
    await tap('保存并检测连接');
    expect(runtime.calls.last, {...target, 'launch': runtime.launch});
    expect(find.textContaining('mcp-offline'), findsOneWidget);
    runtime.status = 'online';
    await tap('保存并检测连接');
    expect(find.text('已连接，可用工具数 · 20'), findsOneWidget);
    await tap('自动启动');
    await tap('保存');
    expect(runtime.calls.last, {...target, 'launch': null});
    expect(tester.takeException(), isNull);
  });
}
