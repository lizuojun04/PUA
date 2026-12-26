import 'package:dsh_client/dsh_client.dart';

List<AgentOption> channelModelOptions(String backend, ModelChannel channel) =>
    channel.modelOptions[backend] ?? const [];

String? resolveChatModel(List<AgentOption> options, String? choice) {
  if (choice == null) return null;
  if (options.any((m) => m.id == choice)) return choice;
  return options.where((m) => m.label == choice).firstOrNull?.id;
}
