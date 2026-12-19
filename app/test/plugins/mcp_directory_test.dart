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

class _Runtime extends MobileRuntime {
  _Runtime() : super(AgentsAddress(uri: Uri.parse('http://localhost'), token: 'fixture'));
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> request(String action, [Map<String, Object?> args = const {}]) async {
    calls.add(action);
    return {};
  }
}

void main() {
  test('npm package must expose a CLI for this guest OS, architecture and C library', () {
    const cli = {
      'bin': {'run': 'cli.js'},
    };
    expect(npmSupportsGuest(cli, 'arm64'), isTrue);
    expect(npmSupportsGuest({}, 'arm64'), isFalse);
    expect(
      npmSupportsGuest({
        ...cli,
        'cpu': ['x64'],
      }, 'arm64'),
      isFalse,
    );
    expect(
      npmSupportsGuest({
        ...cli,
        'os': ['!linux'],
      }, 'arm64'),
      isFalse,
    );
    expect(npmSupportsGuest({...cli, 'os': 'win32'}, 'x64'), isFalse);
    expect(npmSupportsGuest({...cli, 'libc': 'musl'}, 'arm64'), isFalse);
  });

  const query = (source: McpSource.registry, search: '小红书', cursor: 'a/b:1+two');
  test('keeps the registry cursor and all transports, only builds supported configurations', () {
    final uri = mcpDirectoryUrl(query);
    expect(uri.queryParameters['cursor'], query.cursor);
    expect(uri.queryParameters['search'], 'xiaohongshu');
    final data = parseMcpPage(query, {
      'metadata': {'nextCursor': 'next'},
      'servers': [
        {
          'server': {
            'name': 'io.example/notes',
            'remotes': [
              {
                'type': 'streamable-http',
                'url': 'https://example.org/{team}',
                'headers': [
                  {'name': 'Authorization', 'value': 'Bearer {key}', 'isSecret': true},
                ],
              },
            ],
            'packages': [
              {'registryType': 'oci', 'identifier': 'container'},
              {
                'registryType': 'npm',
                'identifier': '@example/notes',
                'version': '1.2.3',
                'packageArguments': [
                  {'type': 'positional', 'value': 'serve'},
                ],
                'environmentVariables': [
                  {'name': 'NOTES_TOKEN', 'isRequired': true},
                ],
              },
              {'registryType': 'pypi', 'identifier': 'notes', 'version': '1.2.3'},
            ],
          },
        },
      ],
    });
    expect(data.next, 'next');
    final listing = data.entries.single;
    expect(listing.suggestedName({'notes'}), 'notes-2');
    final variants = listing.variants;
    expect(variants.map((v) => v.supported), [true, false, true, true]);
    expect(variants.first.fields.keys, ['team', 'key']);
    expect(variants.first.settings({'team': 'a/b', 'key': 'fixture'}), {
      'transport': 'streamable-http',
      'url': 'https://example.org/a%2Fb',
      'headers': {'Authorization': 'Bearer fixture'},
    });
    expect(variants[2].settings({'NOTES_TOKEN': 'fixture'})['env'], {'NOTES_TOKEN': 'fixture'});
    expect(variants[2].settings({})['args'], [
      'exec',
      '--yes',
      '--ignore-scripts',
      '--',
      '@example/notes@1.2.3',
      'serve',
    ]);
    expect(variants[3].settings({})['command'], 'python3');
    expect(McpVariant('npm', {'identifier': 'https://example.org/pkg', 'version': '1.0.0'}).supported, isFalse);
    expect(
      McpVariant('npm', {
        'identifier': 'pkg',
        'version': '1.0.0',
        'environmentVariables': [
          {'name': 'NODE_OPTIONS'},
        ],
      }).supported,
      isFalse,
    );
  });

  test('npm pagination uses the result offset and stops at total', () {
    const npm = (source: McpSource.npm, search: 'rednote', cursor: '30');
    expect(mcpDirectoryUrl(npm).queryParameters['from'], '30');
    final data = parseMcpPage(npm, {
      'objects': [
        {
          'package': {'name': 'rednote-mcp', 'version': '0.1.1'},
        },
      ],
      'total': 31,
    });
    expect(data.next, isNull);
    expect(data.entries.single.variants.single.label, 'rednote-mcp@0.1.1');
    for (final name in ['kimi', 'zcode']) {
      expect(agentMarkOf('acp:$name')?.asset, 'assets/agents/$name.png');
    }
  });

  test('the same npm release appears once with its registry configuration', () {
    McpListing package(String id, String version) => McpListing(id, id, '', [
      McpVariant('npm', {'identifier': 'example-mcp', 'version': version}),
    ]);
    final merged = mergeMcpListings({
      McpSource.registry: (entries: [package('io.example/mcp', '1.0')], next: null),
      McpSource.npm: (entries: [package('npm', '1.0'), package('npm-new', '2.0')], next: null),
    });
    expect(merged.map((e) => e.id), ['io.example/mcp', 'npm-new']);
  });

  testWidgets('with DSH running, host-specific actions stay under Add MCP', (tester) async {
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
          agentMcpAccessProvider.overrideWith((ref) async => []),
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
    expect(find.text('添加 MCP 服务器'), findsNothing);
    await tester.tap(find.text('MCP 服务器 · DSH'));
    await pumpFrames(tester);
    expect(find.text('添加 MCP 服务器'), findsOneWidget);
    expect(find.text('从 Codex / Claude Code 导入'), findsOneWidget);
    expect(mobile.calls, isEmpty);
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
          agentMcpAccessProvider.overrideWith((ref) async => []),
          mcpDirectoryProvider.overrideWith((ref, q) async {
            queries.add(q);
            if (q.source == McpSource.npm) {
              if (q.search == 'github') throw StateError('npm unavailable');
              return (
                entries: [
                  McpListing('npm-only', 'npm-only', '', [
                    McpVariant('npm', {'identifier': 'npm-only', 'version': '1.0'}),
                  ]),
                ],
                next: null,
              );
            }
            return (
              entries: [
                McpListing('io.example/offline', q.cursor == null ? 'First MCP' : 'Second MCP', 'demo', [
                  McpVariant('streamable-http', {'url': 'https://example.org/mcp'}),
                ]),
              ],
              next: q.cursor == null ? 'second' : null,
            );
          }),
        ],
      ),
    );
    await pumpFrames(tester);
    final preset = find.byKey(const ValueKey('mcp-preset-feishu'));
    expect(preset, findsNothing);
    expect(queries, isEmpty);
    await tester.tap(find.text('添加 MCP'));
    await pumpFrames(tester);
    expect(preset, findsOneWidget);
    expect(find.text('手动添加'), findsOneWidget);
    expect(find.text('npm'), findsNothing);
    final field = find.byType(TextField);
    await tester.enterText(field, 'github');
    await tester.pump(const Duration(milliseconds: 400));
    await pumpFrames(tester);
    expect(queries.where((q) => q.search == 'github').map((q) => q.source), containsAll(McpSource.values));
    expect(find.text('First MCP'), findsOneWidget);
    expect(preset, findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'xiaohongshu', composing: TextRange(start: 0, end: 11)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '小红书'));
    await tester.pump(const Duration(milliseconds: 400));
    await pumpFrames(tester);
    expect(queries.where((q) => q.search == '小红书').map((q) => q.source), containsAll(McpSource.values));
    expect(find.text('npm-only'), findsOneWidget);
    expect(find.text('First MCP'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('下一页').first);
    await pumpFrames(tester);
    expect(queries.last, (source: McpSource.registry, search: '小红书', cursor: 'second'));
    expect(find.text('npm-only'), findsNothing);
    expect(find.text('Second MCP'), findsOneWidget);
    await tester.tap(find.text('Second MCP'));
    await pumpFrames(tester);
    expect(find.text('https://example.org/mcp'), findsOneWidget);
    expect(mobile.calls, isEmpty);
    await tester.tap(find.text('保存').last);
    await pumpFrames(tester);
    expect(mobile.calls, ['mcp']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
