import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'workspace_state.dart';

// The browser and its preview routes share a cache key. A backend session ID
// alone can collide with the same ID on another host or with a DSH session.
const agentWorkspacePrefix = 'agent-workspace:';

String agentWorkspaceId(HostRef host, String key) =>
    '$agentWorkspacePrefix${host.kind.name}/${Uri.encodeComponent(host.id)}/$key';

final agentWorkspaceProvider = Provider.autoDispose.family<({String key, String root})?, String>((ref, id) {
  final host = ref.watch(activeHostProvider);
  final (key, root) = ref.watch(agentChatProvider.select((view) => (view.conversationKey, view.cwd)));
  if (key == null || root == null || id != agentWorkspaceId(host, key)) return null;
  return (key: key, root: root);
});

WorkspaceSource? agentWorkspaceSource(Ref ref, String id) {
  final session = ref.watch(agentWorkspaceProvider(id));
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (session == null || client == null) return null;
  final channel = client.openAgentChannel();
  final changes = StreamController<void>.broadcast();
  // Refresh after tool activity and at turn completion, without polling an idle phone.
  ref.listen(agentChatProvider.select((v) => (v.items.length, v.running)), (_, _) => changes.add(null));
  ref.onDispose(() {
    unawaited(changes.close());
    unawaited(channel.dispose());
  });
  return AgentWorkspaceSource(channel, session.key, changes.stream);
}

class AgentWorkspaceSource implements WorkspaceSource {
  AgentWorkspaceSource(this.channel, this.key, this.changes);

  final AgentChannel channel;
  final String key;
  final Stream<void> changes;

  Future<Map<String, Object?>> _ask(String action, String path, [Map<String, Object?> args = const {}]) async {
    try {
      final result = await channel.request('workspace', {'key': key, 'action': action, 'path': path, ...args});
      return result as Map<String, Object?>;
    } on DshRemoteException catch (error) {
      final code = error.code.replaceFirst('agent-backends/', '');
      throw DshRemoteException(code == 'unknown-op' ? 'gateway/unsupported' : code, error.message);
    }
  }

  @override
  Future<DshWorkspaceListing> list(String path) async =>
      DshWorkspaceListing.fromJson(await _ask('list', path), fallbackPath: path);

  @override
  Future<DshFileStat> stat(String path) async => DshFileStat.fromJson(await _ask('stat', path));

  @override
  Future<DshWorkspaceText> read(String path, {int offset = 1, int limit = 500}) async => DshWorkspaceText.fromJson(
    await _ask('read', path, {'offset': offset, 'limit': limit.clamp(1, workspaceMaxPageLines)}),
  );

  @override
  Future<DshWorkspaceBytes> readWindow(String path, {int offset = 0, required int length}) async {
    final result = await _ask('bytes', path, {'offset': offset, 'length': length});
    final metadata = DshFileStat.fromJson(result);
    return DshWorkspaceBytes(
      data: base64Decode(result['data']! as String),
      eof: result['eof'] == true,
      absolutePath: metadata.absolutePath,
      version: metadata.version,
      bytes: metadata.bytes,
      offset: offset,
    );
  }

  @override
  Future<List<FileReferenceCandidate>> search(String query) async {
    final result = await _ask('search', '', {'query': query});
    return (result['matches']! as List).map(FileReferenceCandidate.fromJson).nonNulls.toList();
  }

  @override
  Stream<DshWorkspaceWatchFrame> watch(String path) async* {
    yield const DshWorkspaceWatchReady();
    yield* changes.map((_) => DshWorkspaceWatchChange(absolutePath: path));
  }
}
