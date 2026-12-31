import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/state/agent_mcp_access.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/custom_mcp_state.dart';
import 'package:dsh_app/state/mcp_registry.dart';
import 'package:dsh_app/state/mobile_runtime.dart';
import 'package:dsh_app/ui/chat/agent/agent_mark.dart';
import 'package:dsh_app/ui/plugins/connectors_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import 'support/fake_plugin_host.dart';

const _registry = (id: 'official-test', name: 'MCP Registry', packageKind: null);
const _packages = (id: 'packages-test', name: 'npm', packageKind: 'npm');

class _Runtime extends MobileRuntime {
  _Runtime() : super(AgentsAddress(uri: Uri.parse('http://localhost'), token: 'fixture'));
  final calls = <String>[];
  final discovered = <Map<String, Object>>[];
  final sources = <Map<String, Object>>[];
  final migrated = <String>[];
  final installed = <String>{};
  @override
  Future<Map<String, dynamic>> request(String action, [Map<String, Object?> args = const {}]) async {
    if (action == 'mcp-directory-sources') {
      return {
        'sources': [
          for (final s in [_registry, _packages]) {'id': s.id, 'name': s.name, 'packageKind': s.packageKind},
        ],
      };
    }
    calls.add(action);
    if (action == 'mcp-import') {
      if (args['pick'] case final String id) {
        migrated.add(id);
        discovered.removeWhere((row) => row['id'] == id);
      }
      return {
        'found': [...discovered],
        'sources': [...sources],
      };
    }
    if (action == 'mcp-variant') {
      return {
        ...args['variant'] as Map,
        'label': 'weixin-search-mcp@0.2.1',
        'supported': true,
        'preview': {
          'command': 'python3',
          'args': ['weixin-search-mcp', '--transport', 'stdio'],
        },
      };
    }
    if (action == 'connectors') {
      if (args['op'] == 'install') installed.add(args['id'] as String);
      if (args['op'] == 'uninstall') installed.remove(args['id']);
      return {
        'installed': [
          for (final id in installed)
            {
              'id': id,
              'enabled': true,
              'account': {
                'key': id,
                'copy': <String, dynamic>{},
                'display': <String, dynamic>{'phase': 'disconnected'},
              },
            },
        ],
      };
    }
    return {};
  }
}

void main() {
  test('directory icons match theme, skip invalid links and use package owner when available', () {
    final entry = McpListing.fromHost({
      'id': 'io.example/test',
      'title': 'test',
      'icons': [
        {'src': 'http://localhost/test'},
        {'src': 'https://example.org/light.svg', 'theme': 'light'},
        {'src': 'https://example.org/dark.png', 'theme': 'dark'},
      ],
    });
    expect(entry.icon(dark: true)?.url, 'https://example.org/dark.png');
    expect(entry.icon(dark: false)?.svg, isTrue);
    const npm = McpListing('test', 'Example', '', [], repository: 'git+https://github.com/example/repo.git');
    expect(npm.icon(dark: true)?.url, 'https://github.com/example.png?size=96');
  });

  McpVariant packageVariant(String name, String version) => McpVariant.fromHost({
    'kind': 'npm',
    'label': '$name@$version',
    'spec': {'identifier': name, 'version': version},
    'supported': true,
  });

  test('Host variants preserve fields, name collision handling and preview metadata', () {
    final listing = McpListing.fromHost({
      'id': 'io.example/notes',
      'title': 'Notes',
      'variants': [
        {
          'kind': 'streamable-http',
          'label': 'Notes',
          'spec': {'url': 'https://example.org/{team}'},
          'supported': true,
          'fields': {
            'team': {'isRequired': true},
            'key': {'isSecret': true},
          },
          'preview': {'transport': 'streamable-http'},
        },
        {'kind': 'oci', 'label': 'Image', 'spec': {}, 'supported': false},
      ],
    });
    expect(listing.suggestedName({'notes'}), 'notes-2');
    expect(listing.variants.map((v) => v.supported), [true, false]);
    expect(listing.variants.first.fields.keys, ['team', 'key']);
    expect(listing.variants.first.preview['transport'], 'streamable-http');
    for (final name in ['kimi', 'zcode']) {
      expect(agentMarkOf(name)?.asset, 'assets/agents/$name.png');
    }
  });

  test('the same npm release appears once with its registry configuration', () {
    McpListing package(String id, String version) => McpListing(id, id, '', [packageVariant('example-mcp', version)]);
    final merged = mergeMcpListings({
      _registry: (entries: [package('io.example/mcp', '1.0')], next: null),
      _packages: (entries: [package('npm', '1.0'), package('npm-new', '2.0')], next: null),
    });
    expect(merged.map((e) => e.id), ['io.example/mcp', 'npm-new']);
  });

  testWidgets('scan table keeps literal paths and distinguishes empty from unavailable files on desktop and phone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final mobile = _Runtime();
    addTearDown(mobile.close);
    const path = '/home/用户/a|b/**demo**/.gemini/config/mcp_config.json';
    mobile.sources.addAll([
      {'agent': 'claude', 'file': '/work/.mcp.json', 'status': 'missing'},
      {'agent': 'codex', 'file': '/work/config.toml', 'status': 'empty', 'count': 0},
      {'agent': 'agy', 'file': path, 'status': 'found', 'count': 2},
      {'agent': 'opencode', 'file': '/work/opencode.json', 'status': 'unreadable'},
    ]);
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      testApp(
        const ConnectorsPage(),
        overrides: [
          ...pluginOverrides(HostConnection(client: client, isLocal: true, hasDsh: false)),
          mobileRuntimeProvider.overrideWithValue(mobile),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([])),
        ],
      ),
    );
    await pumpFrames(tester);
    await tester.ensureVisible(find.text('扫描详情'));
    await tester.tap(find.text('扫描详情'));
    await pumpFrames(tester);
    final table = tester.widget<DataTable>(find.byType(DataTable));
    expect(table.columns.map((c) => (c.label as Text).data), ['智能体', '状态', '数量', '配置文件']);
    expect(table.rows.map((r) => (r.cells[1].child as Text).data), ['文件不存在', '未配置 MCP', '已发现', '读取失败']);
    expect(table.rows.map((r) => (r.cells[2].child as Text).data), ['—', '0', '2', '—']);
    expect(find.text(path), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844);
    await pumpFrames(tester);
    final before = tester.getTopLeft(find.text(path));
    await tester.drag(find.byType(DataTable), const Offset(-300, 0));
    await pumpFrames(tester);
    expect(tester.getTopLeft(find.text(path)).dx, lessThan(before.dx));
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await pumpFrames(tester);
    expect(find.byType(DataTable), findsNothing);
    expect(mobile.migrated, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('native MCPs require confirmation and identical definitions offer to merge', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final mobile = _Runtime();
    addTearDown(mobile.close);
    mobile.discovered.addAll([
      {
        'agent': 'kimi',
        'file': '/root/.kimi/mcp.json',
        'id': 'first',
        'status': 'ready',
        'name': 'personal',
        'target': 'node',
        'transport': 'stdio',
      },
      {
        'agent': 'zcode',
        'file': '/home/用户/a|b/**dir**/.zcode/config.json',
        'project': '/home/用户/a|b/**dir**',
        'target': 'example.org',
        'transport': 'streamable-http',
        'id': 'second',
        'status': 'ready',
        'name': 'shared',
        'merge': 'hosted',
      },
    ]);
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    await tester.pumpWidget(
      testApp(
        const ConnectorsPage(),
        overrides: [
          ...pluginOverrides(HostConnection(client: client, isLocal: true, hasDsh: false)),
          mobileRuntimeProvider.overrideWithValue(mobile),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([])),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(find.text('发现的 MCP'), findsOneWidget);
    expect(find.textContaining('Kimi Code'), findsOneWidget);
    expect(find.textContaining('ZCode'), findsOneWidget);
    await tester.tap(find.text('personal'));
    await pumpFrames(tester);
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Table));
    expect(tester.widget<Table>(fields).children.length, 4);
    for (final value in ['配置文件', '/root/.kimi/mcp.json', '启动程序', 'node', '授权给', 'Kimi Code', '授权范围', '当前主机的所有工作区']) {
      expect(find.descendant(of: fields, matching: find.text(value)), findsOneWidget);
    }
    await tester.tap(find.text('取消'));
    await pumpFrames(tester);
    expect(mobile.migrated, isEmpty);
    await tester.tap(find.text('shared'));
    await pumpFrames(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpFrames(tester);
    expect(tester.widget<Table>(fields).children.length, 6);
    for (final value in ['服务主机', 'example.org', '合并到', 'hosted', '来源项目', '/home/用户/a|b/**dir**', 'ZCode']) {
      expect(find.descendant(of: fields, matching: find.text(value)), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    expect(mobile.migrated, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, '合并授权'));
    await pumpFrames(tester);
    expect(mobile.migrated, ['second']);
    expect(find.text('shared'), findsNothing);
    expect(find.text('personal'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('all primary agents see the same catalog', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final mobile = _Runtime();
    addTearDown(mobile.close);
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    await tester.pumpWidget(
      testApp(
        const ConnectorsPage(),
        overrides: [
          ...pluginOverrides(HostConnection(client: client, isLocal: true)),
          mobileRuntimeProvider.overrideWithValue(mobile),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([])),
          customMcpManageableProvider.overrideWithValue(true),
          mcpDirectoryProvider.overrideWith((ref, q) async => (entries: <McpListing>[], next: null)),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(find.text('添加 MCP 服务器'), findsNothing);
    await tester.tap(find.text('添加 MCP'));
    await pumpFrames(tester);
    expect(find.text('手动添加'), findsOneWidget);
    expect(find.text('常用模板'), findsNothing);
    expect(find.text('添加 MCP 服务器'), findsNothing);
    expect(find.text('MCP 服务器 · DSH'), findsNothing);
    expect(find.text('官方连接器'), findsOneWidget);
    expect(find.text('从 Codex / Claude Code 导入'), findsNothing);
    expect(mobile.calls.toSet(), {'connectors', 'mcp-import'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('third-party entries are searchable previews until explicitly saved', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(430, 1460));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final mobile = _Runtime();
    addTearDown(mobile.close);
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    await tester.pumpWidget(
      testApp(
        const ConnectorsPage(),
        brightness: Brightness.dark,
        overrides: [
          ...pluginOverrides(HostConnection(client: client, isLocal: true, hasDsh: false)),
          mobileRuntimeProvider.overrideWithValue(mobile),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([])),
          mcpDirectoryProvider.overrideWith((ref, q) async => (entries: <McpListing>[], next: null)),
        ],
      ),
    );
    await pumpFrames(tester);
    await tester.tap(find.text('添加 MCP'));
    await pumpFrames(tester);
    final group = tester.getTopLeft(find.text('第三方常用连接器')).dy;
    expect(group, greaterThan(tester.getTopLeft(find.text('官方连接器')).dy));
    expect(group, lessThan(tester.getTopLeft(find.text('在线目录')).dy));
    expect(find.text('xiaohongshu-mcp'), findsOneWidget);
    expect(find.text('weixin_search_mcp'), findsOneWidget);
    Future<void> search(String term) async {
      await tester.enterText(find.byType(TextField), term);
      await tester.pump(const Duration(milliseconds: 400));
      await pumpFrames(tester);
    }

    await search('小红书');
    expect(find.text('weixin_search_mcp'), findsNothing);
    await tester.tap(find.text('xiaohongshu-mcp'));
    await pumpFrames(tester);
    expect(find.textContaining('18060/mcp'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('mcp-host-url'))).controller!.text, isEmpty);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('mcp-host-name'))).controller!.text, 'xiaohongshu-mcp');
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    await search('weixin_search_mcp');
    expect(find.text('xiaohongshu-mcp'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('connector-weixin_search_mcp')));
    await pumpFrames(tester);
    expect(find.text('weixin-search-mcp@0.2.1'), findsOneWidget);
    expect(find.textContaining('--transport stdio'), findsOneWidget);
    expect(mobile.installed, isEmpty);
    expect(mobile.calls.toSet(), {'connectors', 'mcp-import', 'mcp-variant'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('installation moves a connector from Add to Manage without launching DSH', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final mobile = _Runtime();
    addTearDown(mobile.close);
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    await tester.pumpWidget(
      testApp(
        const ConnectorsPage(),
        overrides: [
          ...pluginOverrides(HostConnection(client: client, isLocal: true, hasDsh: false)),
          mobileRuntimeProvider.overrideWithValue(mobile),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([])),
          mcpDirectoryProvider.overrideWith((ref, q) async => (entries: <McpListing>[], next: null)),
        ],
      ),
    );
    await pumpFrames(tester);
    final row = find.byKey(const ValueKey('connector-feishu'));
    expect(row, findsNothing);
    await tester.tap(find.text('添加 MCP'));
    await pumpFrames(tester);
    await tester.tap(find.descendant(of: row, matching: find.text('安装')));
    await pumpFrames(tester);
    expect(mobile.installed, {'feishu'});
    expect(find.text('卸载'), findsOneWidget);
    await tester.tap(find.text('卸载'));
    await pumpFrames(tester);
    await tester.tap(find.text('取消'));
    await pumpFrames(tester);
    await tester.tapAt(const Offset(22, 65));
    await pumpFrames(tester);
    expect(row, findsNothing);
    await tester.tap(find.text('管理'));
    await pumpFrames(tester);
    expect(row, findsOneWidget);
    expect(mobile.calls.toSet(), {'connectors', 'mcp-import'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('standalone agents browse pages without starting a plugin service or granting a tool', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final queries = <McpQuery>[];
    final mobile = _Runtime();
    addTearDown(mobile.close);
    final client = DshClient.withCarrier(FakePluginCarrier());
    addTearDown(client.close);
    await tester.pumpWidget(
      testApp(
        const ConnectorsPage(),
        overrides: [
          ...pluginOverrides(HostConnection(client: client, isLocal: true, hasDsh: false)),
          mobileRuntimeProvider.overrideWithValue(mobile),
          agentMcpAccessProvider.overrideWith((ref) async => AgentMcpOverview([])),
          mcpDirectoryProvider.overrideWith((ref, q) async {
            queries.add(q);
            if (q.source == _packages) {
              if (q.search == 'github') throw StateError('npm unavailable');
              return (
                entries: [
                  McpListing('npm-only', 'npm-only', '', [packageVariant('npm-only', '1.0')]),
                ],
                next: null,
              );
            }
            return (
              entries: [
                McpListing('io.example/offline', q.cursor == null ? 'First MCP' : 'Second MCP', 'demo', [
                  McpVariant.fromHost({
                    'kind': 'streamable-http',
                    'label': 'https://example.org/mcp',
                    'supported': true,
                    'spec': {'url': 'https://example.org/mcp'},
                  }),
                ]),
              ],
              next: q.cursor == null ? 'second' : null,
            );
          }),
        ],
      ),
    );
    await pumpFrames(tester);
    expect(queries, isEmpty);
    await tester.tap(find.text('添加 MCP'));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('connector-feishu')), findsOneWidget);
    expect(find.text('手动添加'), findsOneWidget);
    expect(find.text('常用模板'), findsNothing);
    expect(find.text('npm'), findsNothing);
    final field = find.byType(TextField);
    await tester.enterText(field, 'github');
    await tester.pump(const Duration(milliseconds: 400));
    await pumpFrames(tester);
    expect(queries.where((q) => q.search == 'github').map((q) => q.source), containsAll([_registry, _packages]));
    expect(find.text('First MCP'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'xiaohongshu', composing: TextRange(start: 0, end: 11)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '小红书'));
    await tester.pump(const Duration(milliseconds: 400));
    await pumpFrames(tester);
    expect(queries.where((q) => q.search == '小红书').map((q) => q.source), containsAll([_registry, _packages]));
    expect(find.text('npm-only'), findsOneWidget);
    expect(find.text('First MCP'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('下一页').first);
    await pumpFrames(tester);
    expect(queries.last, (source: _registry, search: '小红书', cursor: 'second'));
    expect(find.text('npm-only'), findsNothing);
    expect(find.text('Second MCP'), findsOneWidget);
    await tester.tap(find.text('Second MCP'));
    await pumpFrames(tester);
    expect(find.text('https://example.org/mcp'), findsOneWidget);
    expect(mobile.calls.toSet(), {'connectors', 'mcp-import'});
    await tester.tap(find.text('保存').last);
    await pumpFrames(tester);
    expect(mobile.calls.where((a) => a != 'connectors' && a != 'mcp-import'), ['mcp']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
