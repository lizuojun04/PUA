import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_client/dsh_client.dart';

List<AgentOption> fixtureModes(String id) => advertisedModes(switch (id) {
  'codex' => ['read-only', 'auto', 'full-access'],
  'claude' => ['default', 'acceptEdits', 'plan', 'bypassPermissions'],
  'acp:agy' => ['default', 'accept-edits', 'auto', 'plan', 'bypassPermissions'],
  _ => ['default', 'bypassPermissions'],
});
