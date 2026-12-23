/// DSH_LIVE_URL='http://127.0.0.1:41629/?token=...' dart test test/live_custom_mcp_test.dart
@Tags(['live'])
library;

import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  final url = Platform.environment['DSH_LIVE_URL'];
  final skip = url == null ? 'set DSH_LIVE_URL to run live custom MCP tests' : null;

  test('custom MCP servers round-trip through the Connectors service', skip: skip, () async {
    final client = await DshClient.connect(launchUrl: url);
    addTearDown(client.close);
    if (await client.listCustomMcpServers() == null) {
      final result = await client.setBundleEnabled(connectorsBundle, true);
      expect(result.application, PluginApplication.applied);
    }
    Future<CustomMcpServerList> list() async {
      for (var i = 0; i < 40; i++) {
        if (await client.listCustomMcpServers() case final list?) return list;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      fail('connectors/watchServers never came up');
    }

    expect((await list()).available, isTrue);
    const draft = McpServerDraft(
      name: 'live-docs',
      url: 'https://mcp.example.invalid/v1',
      auth: McpAuthentication.token,
      token: 'fixture-live-token',
    );
    await client.saveCustomMcpServer(draft, revision: (await list()).revision!);
    var row = (await list()).servers.singleWhere((s) => s.name == 'live-docs');
    expect(row.id, 'mcp-server-live-docs');
    expect(row.draft!.tokenRef, isNotNull);
    expect(row.raw.toString(), isNot(contains('fixture-live-token')));

    await client.setCustomMcpServerEnabled(row.id, false, revision: (await list()).revision!);
    row = (await list()).servers.singleWhere((s) => s.id == row.id);
    expect(row.state, 'off');

    final edit = row.draft!;
    await client.saveCustomMcpServer(
      McpServerDraft(
        name: edit.name,
        url: 'https://mcp.example.invalid/v2',
        auth: edit.auth,
        tokenRef: edit.tokenRef,
        headers: const [McpDraftRow(key: 'X-Team', value: 'go')],
      ),
      revision: (await list()).revision!,
      id: row.id,
    );
    row = (await list()).servers.singleWhere((s) => s.id == row.id);
    expect(row.raw!['url'], 'https://mcp.example.invalid/v2');
    expect(row.draft!.tokenRef, edit.tokenRef);
    expect(row.draft!.headers.single.key, 'X-Team');

    await expectLater(
      client.saveCustomMcpServer(draft, revision: 'stale'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'connectors/conflict')),
    );

    final sources = await client.scanMcpImports();
    final echo = sources.expand((s) => s.servers).singleWhere((s) => s.name == 'echo');
    expect(echo.blocked, isNull);
    final results = await client.importMcpServers([echo]);
    expect(results.single.imported, isTrue, reason: results.single.message);
    final imported = (await list()).servers.singleWhere((s) => s.name == 'echo');
    await client.removeCustomMcpServer(imported.id, revision: (await list()).revision!);

    await client.removeCustomMcpServer(row.id, revision: (await list()).revision!);
    expect((await list()).servers.where((s) => s.name == 'live-docs'), isEmpty);
  });
}
