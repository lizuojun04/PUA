import '../l10n/l10n.dart';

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
  'codex': AgentBrand('Codex', 'codex', intro: (l) => l.agentIntroCodex),
  'claude': AgentBrand('Claude', 'claude', intro: (l) => l.agentIntroClaude),
  'claude-code': const AgentBrand('Claude Code', 'claude'),
  'agy': AgentBrand('Antigravity', 'antigravity', intro: (l) => l.agentIntroAgy),
  'pi': AgentBrand('Pi', 'pi', mono: true, intro: (l) => l.agentIntroPi),
  'opencode': const AgentBrand('OpenCode', 'opencode', mono: true),
  'kimi': const AgentBrand('Kimi Code', 'kimi'),
  'zcode': const AgentBrand('ZCode', 'zcode'),
};
