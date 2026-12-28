import '../../../plugins/agent_brands.dart';

String mcpAgentName(String address) {
  final id = address.split('/').first;
  return agentBrands[id]?.name ?? (id.startsWith('acp:') ? id.substring(4) : id);
}
