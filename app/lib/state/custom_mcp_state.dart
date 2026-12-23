import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart' show activeConnectionProvider;

final customMcpServersProvider = StreamProvider.autoDispose<CustomMcpServerList?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? Stream.value(null) : client.watchCustomMcpServers();
}, retry: (_, _) => null);

final connectorsBundleProvider = FutureProvider.autoDispose<PluginBundle?>((ref) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.supportsEndpoint('pluginManager/listBundles')) return null;
  return (await client.listBundles())
      .where((b) => b.name == connectorsBundle && b.availability != 'missing')
      .firstOrNull;
}, retry: (_, _) => null);

final customMcpManageableProvider = Provider.autoDispose<bool>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.supportsEndpoint('connectors/watchServers')) return false;
  final list = ref.watch(customMcpServersProvider).value;
  if (list != null) return list.available;
  if (!client.supportsEndpoint('pluginManager/setBundleEnabled')) return false;
  return ref.watch(connectorsBundleProvider).value != null;
});

enum CustomMcpUnavailable { disconnected, refused, unsupported }

class CustomMcpUnavailableException implements Exception {
  const CustomMcpUnavailableException(this.reason, [this.message]);
  final CustomMcpUnavailable reason;

  final String? message;
}

class CustomMcpChangedException implements Exception {
  const CustomMcpChangedException();
}

final customMcpActionsProvider = Provider<CustomMcpActions>(CustomMcpActions.new);

class CustomMcpActions {
  CustomMcpActions(this._ref, {this.poll = const Duration(milliseconds: 300)});

  final Ref _ref;
  final Duration poll;

  DshClient get _client {
    final client = _ref.read(activeConnectionProvider).value?.client;
    if (client == null) throw const CustomMcpUnavailableException(CustomMcpUnavailable.disconnected);
    return client;
  }

  Future<CustomMcpServerList> ensure() async {
    final client = _client;
    final list = await client.listCustomMcpServers() ?? await _enable(client);
    if (!list.available) throw const CustomMcpUnavailableException(CustomMcpUnavailable.unsupported);
    return list;
  }

  Future<CustomMcpServerList> _enable(DshClient client) async {
    final result = await client.setBundleEnabled(connectorsBundle, true);
    if (result.application != PluginApplication.applied) {
      throw CustomMcpUnavailableException(CustomMcpUnavailable.refused, result.error?.diagnostic);
    }
    _ref.invalidate(connectorsBundleProvider);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(poll);
      if (await client.listCustomMcpServers() case final list?) {
        _ref.invalidate(customMcpServersProvider);
        return list;
      }
    }
    throw const CustomMcpUnavailableException(CustomMcpUnavailable.unsupported);
  }

  Future<void> save(McpServerDraft draft, {CustomMcpServer? base}) async =>
      _client.saveCustomMcpServer(draft, revision: (await _current(base)).revision!, id: base?.id);

  Future<void> setEnabled(String id, bool enabled) async =>
      _client.setCustomMcpServerEnabled(id, enabled, revision: (await ensure()).revision!);

  Future<void> remove(CustomMcpServer base) async =>
      _client.removeCustomMcpServer(base.id, revision: (await _current(base)).revision!);

  Future<CustomMcpServerList> _current(CustomMcpServer? base) async {
    final list = await ensure();
    if (base == null) return list;
    final now = list.servers.where((row) => row.id == base.id).firstOrNull;
    if (now == null || jsonEncode(now.raw) != jsonEncode(base.raw)) throw const CustomMcpChangedException();
    return list;
  }

  Future<List<McpImportSource>> scan() async {
    await ensure();
    return _client.scanMcpImports();
  }

  Future<List<McpImportResult>> import(List<McpImportItem> items) => _client.importMcpServers(items);
}
