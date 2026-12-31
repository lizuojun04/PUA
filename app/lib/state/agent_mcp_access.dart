import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'connection_state.dart';
import 'custom_mcp_state.dart';
import 'host_projection.dart';
import 'mcp_host_servers_state.dart';

class AgentMcpAccess {
  AgentMcpAccess.fromJson(Map row)
    : origin = row['origin'] as String?,
      packageName = row['packageName'] as String?,
      packageVersion = row['packageVersion'] as String?,
      revision = row['revision'] as String?,
      name = row['name'] as String,
      source = row['source'] as String,
      version = row['version'] as String,
      excludedAgents = (row['excludedAgents'] as List? ?? []).cast<String>().toSet(),
      shareable = row['shareable'] != false,
      agents = (row['agents'] as List).cast<String>().toSet(),
      localHttp = row['localHttp'] == true,
      supervised = row['supervised'] == true,
      shared = row['shared'] == true,
      available = row['available'] == true,
      nativeAccess = switch (row['nativeAccess']) {
        {'id': final String id, 'label': final String label, 'enabled': final bool enabled} => (
          id: id,
          label: label,
          enabled: enabled,
        ),
        _ => null,
      };

  final String? origin;
  final String? packageName;
  final String? packageVersion;
  final String? revision;
  final String name;
  final String source;
  final String version;
  final Set<String> agents;
  final Set<String> excludedAgents;
  final bool shareable;
  final bool localHttp;
  final bool supervised;
  final bool shared;
  final bool available;
  final ({String id, String label, bool enabled})? nativeAccess;
}

class McpReload {
  McpReload.fromJson(Map row)
    : key = row['key'] as String,
      instanceId = row['instanceId'] as String,
      backendId = row['backendId'] as String,
      title = row['title'] as String,
      idle = row['idle'] as bool;

  final String key, instanceId, backendId, title;
  final bool idle;
}

class AgentMcpOverview {
  const AgentMcpOverview(this.servers, {this.policy, this.reloads = const []});
  AgentMcpOverview.fromJson(Map data)
    : servers = (data['servers'] as List).cast<Map>().map(AgentMcpAccess.fromJson).toList(),
      policy = data['agentPolicy'] as String?,
      reloads = (data['reloads'] as List? ?? []).cast<Map>().map(McpReload.fromJson).toList();

  final List<AgentMcpAccess> servers;
  final String? policy;
  final List<McpReload> reloads;
}

Future<Map> _request(DshClient client, String op, Map<String, Object?> args) async {
  final channel = client.openAgentChannel();
  try {
    return await channel.request(op, args) as Map;
  } finally {
    await channel.dispose();
  }
}

final agentMcpAccessProvider = FutureProvider.autoDispose<AgentMcpOverview?>((ref) async {
  final client = ref.watch(chatConnectionProvider)?.client;
  if (client == null || !client.canReachAgentBackends) return null;
  if (ref.watch(activeConnectionProvider).value?.hasDsh == true) {
    ref.watch(mcpHostServersProvider);
    ref.watch(customMcpServersProvider);
  }
  ref.watch(hostConfigProvider);
  return AgentMcpOverview.fromJson(await _request(client, 'mcp-access', {}));
}, retry: (_, _) => null);

Future<void> setAgentMcpPolicy(DshClient client, String mode) async {
  await _request(client, 'mcp-policy-set', {'mode': mode});
}

Future<void> reloadAgentMcp(DshClient client, McpReload session) async {
  await _request(client, 'mcp-reload', {'key': session.key, 'instanceId': session.instanceId});
}

Future<void> saveAgentMcpAccess(DshClient client, AgentMcpAccess server, Set<String> agents, bool shared) async {
  await _request(client, 'mcp-access-set', {
    'name': server.name,
    'version': server.version,
    'agents': agents.toList()..sort(),
    'shared': shared && agents.isNotEmpty,
  });
}
