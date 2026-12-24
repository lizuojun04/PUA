import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/host_projection.dart';
import 'package:dsh_app/state/sessions_state.dart' show currentSessionProvider;
import 'package:dsh_app/ui/chat/agent/agent_handoff_sheet.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an SSH host restores its own primary ahead of its last active agent', () async {
    const host = HostRef.ssh('lab');
    SharedPreferences.setMockInitialValues({
      ActiveHostController.prefsKey: host.encode(),
      'primary_agent.local.local': 'claude',
      'primary_agent.ssh.lab': 'claude',
      AgentBackendChoiceController.keyFor(host): 'acp:dsh',
    });
    final container = ProviderContainer(
      overrides: [
        hostPreferencesProvider.overrideWith((ref) {
          final host = ref.watch(activeHostProvider);
          return {'defaultAgent': host == HostRef.local || host == const HostRef.ssh('lab') ? 'codex' : null};
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(activeHostProvider.notifier).ready;
    expect(container.read(activeHostProvider), host);
    container.read(agentBackendChoiceProvider);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(agentBackendChoiceProvider), 'codex');
  });

  test('switching hosts remembers the selected agent and native chat separately', () async {
    SharedPreferences.setMockInitialValues({'primary_agent.ssh.lab': 'claude'});
    final container = ProviderContainer(
      overrides: [
        hostPreferencesProvider.overrideWith((ref) {
          final host = ref.watch(activeHostProvider);
          return {'defaultAgent': host == HostRef.local || host == const HostRef.ssh('lab') ? 'codex' : null};
        }),
      ],
    );
    addTearDown(container.dispose);
    final hosts = container.read(activeHostProvider.notifier);
    await hosts.ready;
    const lab = HostRef.ssh('lab');
    const other = HostRef.ssh('other');
    hosts.select(lab);
    container.read(agentBackendChoiceProvider);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(agentBackendChoiceProvider), 'codex');
    await container.read(agentBackendChoiceProvider.notifier).select('acp:agy');
    hosts.select(other);
    await container.read(agentBackendChoiceProvider.notifier).select(null);
    container.read(currentSessionProvider.notifier).select('other-chat');
    hosts.select(lab);
    expect(container.read(currentSessionProvider), isNull);
    expect(container.read(agentBackendChoiceProvider), 'acp:agy');
    hosts.select(other);
    expect(container.read(currentSessionProvider), 'other-chat');
    expect(container.read(agentBackendChoiceProvider), isNull);
  });

  test('local primary starts on a cold launch even after a native DSH session', () async {
    SharedPreferences.setMockInitialValues({'primary_agent.local.local': 'claude'});
    final container = ProviderContainer(
      overrides: [
        hostPreferencesProvider.overrideWith((ref) {
          final host = ref.watch(activeHostProvider);
          return {'defaultAgent': host == HostRef.local || host == const HostRef.ssh('lab') ? 'codex' : null};
        }),
      ],
    );
    addTearDown(container.dispose);
    container.read(agentBackendChoiceProvider);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(agentBackendChoiceProvider), 'codex');
    await container.read(agentBackendChoiceProvider.notifier).select('claude');
    expect(container.read(agentBackendChoiceProvider), 'claude');
  });

  test('handoff keeps visible messages and tool results in order, omitting private reasoning', () {
    final longText = '历史段落' * 10000;
    final items = <ChatItem>[
      UserChatItem(
        seq: 1,
        time: DateTime(2026),
        text: longText,
        images: const [],
        files: const [FileAttachment(name: 'plan.md')],
      ),
      const ToolChatItem(
        callId: '1',
        name: 'read',
        arguments: '{}',
        status: ToolStatus.succeeded,
        resultParts: [TextPart('tool-result')],
      ),
      const AssistantChatItem(id: 'a', text: 'final reply', reasoning: 'private'),
    ];
    final full = transcriptHandoff(appL10n, 'Codex', items);
    expect(full, contains(longText));
    expect(full, contains('plan.md'));
    expect(full.indexOf('tool-result'), greaterThan(full.indexOf(longText)));
    expect(full.indexOf('final reply'), greaterThan(full.indexOf('tool-result')));
    expect(full, isNot(contains('private')));
    final summary = chatSummary(items, todos: const [TodoItem('step 1', 'completed'), TodoItem('step 2', 'pending')]);
    expect(summary.completed, ['step 1', 'final reply']);
    expect(summary.todo, ['step 2']);
    expect(agentHandoffText(appL10n, summary, 'Codex').length, lessThan(full.length));
  });
}
