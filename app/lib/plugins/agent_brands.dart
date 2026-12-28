import '../l10n/l10n.dart';

// Localized copy and artwork only. Capabilities always come from the selected Host.
class AgentBrand {
  const AgentBrand(this.name, this.icon, {this.mono = false, this.intro});
  final String name;
  final String icon;
  final bool mono;
  final String Function(L10n)? intro;
}

const _dsh = AgentBrand('DSH', 'dsh');
final agentBrands = <String, AgentBrand>{
  'dsh': _dsh,
  'acp:dsh': _dsh,
  'codex': AgentBrand('Codex', 'codex', intro: (l) => l.agentIntroCodex),
  'claude': AgentBrand('Claude', 'claude', intro: (l) => l.agentIntroClaude),
  'claude-code': const AgentBrand('Claude Code', 'claude'),
  'acp:agy': AgentBrand('Antigravity', 'antigravity', intro: (l) => l.agentIntroAgy),
  'acp:pi': AgentBrand('Pi', 'pi', mono: true, intro: (l) => l.agentIntroPi),
  'acp:opencode': const AgentBrand('OpenCode', 'opencode', mono: true),
  'acp:kimi': const AgentBrand('Kimi Code', 'kimi'),
  'acp:zcode': const AgentBrand('ZCode', 'zcode'),
};
