import 'json.dart';
import 'mcp_import.dart';
import 'mcp_server_draft.dart';
import 'mcp_stream.dart';
import 'session_api.dart';

export 'mcp_import.dart';
export 'mcp_server_draft.dart';

const connectorsBundle = '@deepseek-ai/dsh-client-ui-connectors';

class CustomMcpServer {
  const CustomMcpServer({
    required this.id,
    required this.name,
    required this.inherited,
    required this.state,
    this.raw,
    this.error,
  });

  factory CustomMcpServer.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {
      'id': final String id,
      'name': final String name,
      'inherited': final bool inherited,
      'state': final String state,
    }) {
      return CustomMcpServer(
        id: id,
        name: name,
        inherited: inherited,
        state: state,
        raw: asMap(map['raw']),
        error: asString(map['error']),
      );
    }
    throw const FormatException('connectors/watchServers: invalid row');
  }

  final String id;
  final String name;

  final bool inherited;

  final String state;
  final String? error;

  final Map<String, Object?>? raw;

  McpServerDraft? get draft => raw == null ? null : McpServerDraft.fromEntry(name, raw!);
}

class CustomMcpServerList {
  const CustomMcpServerList({required this.available, this.revision, this.servers = const []});

  factory CustomMcpServerList.fromJson(Object? value) {
    final map = asMap(value);
    if (map?['available'] == false) return const CustomMcpServerList(available: false);
    if (map case {'available': true, 'revision': final String revision, 'servers': final List<Object?> servers}) {
      return CustomMcpServerList(
        available: true,
        revision: revision,
        servers: servers.map(CustomMcpServer.fromJson).toList(growable: false),
      );
    }
    throw const FormatException('connectors/watchServers: invalid list');
  }

  final bool available;
  final String? revision;
  final List<CustomMcpServer> servers;
}

extension CustomMcpApi on DshClient {
  Stream<CustomMcpServerList?> watchCustomMcpServers() =>
      watchMcpRemote(this, 'connectors/watchServers', CustomMcpServerList.fromJson);

  Future<CustomMcpServerList?> listCustomMcpServers() => watchCustomMcpServers().first;

  Future<void> saveCustomMcpServer(McpServerDraft draft, {required String revision, String? id}) async {
    await rpc.call('connectors/saveServer', {'draft': draft.toJson(), 'revision': revision, 'id': ?id});
  }

  Future<void> removeCustomMcpServer(String id, {required String revision}) async {
    await rpc.call('connectors/removeServer', {'id': id, 'revision': revision});
  }

  Future<void> setCustomMcpServerEnabled(String id, bool enabled, {required String revision}) async {
    await rpc.call('connectors/setServerEnabled', {'id': id, 'enabled': enabled, 'revision': revision});
  }

  Future<List<McpImportSource>> scanMcpImports() async =>
      asListOrEmpty(await rpc.call('connectors/scanImports')).map(McpImportSource.fromJson).toList(growable: false);

  Future<List<McpImportResult>> importMcpServers(List<McpImportItem> items) async => asListOrEmpty(
    await rpc.call('connectors/importServers', {'picks': [for (final item in items) item.pick]}),
  ).map(McpImportResult.fromJson).toList(growable: false);
}
