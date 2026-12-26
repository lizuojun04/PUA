import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_client/dsh_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final deleted in [false, true]) {
    test('Host catalog overrides sleeping view after ${deleted ? "deletion" : "rename and wake"}', () {
      final c = ProviderContainer(
        overrides: [
          activeAgentBackendProvider.overrideWithValue('codex'),
          agentBackendsProvider.overrideWith((ref) async => null),
          agentChatProvider.overrideWithBuild(
            (ref, n) => AgentChatView(backendId: 'codex', saved: (sessionId: 'a', title: 'Old', cwd: '/test')),
          ),
          agentSessionsProvider(null).overrideWithBuild(
            (ref, n) => AgentSessionsState(
              loaded: true,
              sessions: deleted ? [] : [const AgentSessionSummary(id: 'a', title: 'New', cwd: '/test', running: true)],
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      final rows = c.read(agentSessionRowsProvider(null));
      if (deleted) {
        expect(rows, isEmpty);
      } else {
        expect(rows.single.session.title, 'New');
        expect(rows.single.running, isTrue);
      }
    });
  }
}
