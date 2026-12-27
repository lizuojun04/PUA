import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/commands_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_commands.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/ui/chat/slash_palette.dart';
import 'package:flutter/material.dart';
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
      AgentCommand(name: 'usage', invocation: 'agent:usage'),
      AgentCommand(name: 'off', enabled: false),
      AgentCommand(name: 'new', invocation: 'agent:new', argumentHint: '<name>'),
      AgentCommand(name: 'review'),
      AgentCommand(name: r'$review'),
    ]);
    SlashCommand find(String name) => rows.singleWhere((row) => row.name == name);
    for (final name in ['usage', 'new']) {
      expect(find(name).kind, SlashCommandKind.app);
      expect(find('agent:$name').kind, SlashCommandKind.host);
    }
    expect(rows.any((row) => row.name == 'off'), isFalse);
    expect(find('agent:new').takesInput, isTrue);
    expect(find('review').kind, SlashCommandKind.host);
    expect(find(r'$review').kind, SlashCommandKind.skill);
    const draft = TextEditingValue(text: r'请 $rev 检查', selection: TextSelection.collapsed(offset: 6));
    final skills = agentPalette(rows, draft) as PaletteMatches;
    expect(skills.commands.single.name, r'$review');
    expect(insertAgentSkill(draft, skills.commands.single.name).text, r'请 $review 检查');
    const slash = TextEditingValue(text: '/', selection: TextSelection.collapsed(offset: 1));
    final actions = agentPalette(rows, slash) as PaletteMatches;
    expect(actions.commands.any((row) => row.kind == SlashCommandKind.skill), isFalse);
    final refreshed = menu(const []);
    expect(refreshed.any((row) => row.kind == SlashCommandKind.host), isFalse);
    expect(refreshed.any((row) => row.name == 'new'), isTrue);
  });
}
