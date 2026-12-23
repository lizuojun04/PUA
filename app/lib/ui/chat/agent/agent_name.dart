import 'agent_mark.dart';

String mcpAgentName(String address) {
  return switch (address.split('/').first) {
    AgentMark.dshId || 'acp:dsh' => 'DSH',
    'claude' => 'Claude',
    'codex' => 'Codex',
    'acp:agy' => 'Antigravity',
    'acp:gemini' => 'Gemini',
    'acp:qwen' => 'Qwen',
    'acp:opencode' => 'OpenCode',
    'acp:kimi' => 'Kimi Code',
    'acp:zcode' => 'ZCode',
    'acp:pi' => 'Pi',
    final other => other.startsWith('acp:') ? other.substring(4) : other,
  };
}
