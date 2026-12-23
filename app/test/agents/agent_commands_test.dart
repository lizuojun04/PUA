import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/commands_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_commands.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native slash commands coexist with app actions and disappear on refresh', () {
    List<SlashCommand> menu(List<AgentCommand> commands) => agentSlashCommands(
      appL10n,
      AgentChatView(
        backendId: 'claude',
        capabilities: AgentSessionCapabilities(commands: commands),
      ),
      agent: 'Claude',
    );
    final rows = menu(const [
      AgentCommand(name: 'usage'),
      AgentCommand(name: 'new', argumentHint: '<name>'),
      AgentCommand(name: 'review'),
    ]);
    SlashCommand find(String name) => rows.singleWhere((row) => row.name == name);
    for (final name in ['usage', 'new']) {
      expect(find(name).kind, SlashCommandKind.app);
      expect(find('agent:$name').kind, SlashCommandKind.host);
    }
    expect(find('agent:new').takesInput, isTrue);
    expect(find('review').kind, SlashCommandKind.host);
    final refreshed = menu(const []);
    expect(refreshed.any((row) => row.kind == SlashCommandKind.host), isFalse);
    expect(refreshed.any((row) => row.name == 'new'), isTrue);
  });
}
