import 'package:dsh_client/dsh_client.dart' show AgentCommand;
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/commands_state.dart';
import '../../theme/app_icons.dart';
import '../slash_palette.dart' show slashIcon;

enum AgentSlashAction {
  newChat,
  login,
  channel,
  model,
  mode,
  usage,
  goal,
  compact,
  init,
  details,
  subagents,
  history,
  settings,
  mcp,
  terminal,
}

AgentSlashAction? agentSlashAction(String name) => switch (name) {
  'new' || 'clear' => AgentSlashAction.newChat,
  'login' => AgentSlashAction.login,
  'channel' => AgentSlashAction.channel,
  'model' => AgentSlashAction.model,
  'mode' || 'permissions' || 'approvals' => AgentSlashAction.mode,
  'context' || 'usage' || 'cost' => AgentSlashAction.usage,
  'goal' => AgentSlashAction.goal,
  'compact' => AgentSlashAction.compact,
  'init' => AgentSlashAction.init,
  'status' => AgentSlashAction.details,
  'agents' => AgentSlashAction.subagents,
  'resume' => AgentSlashAction.history,
  'settings' => AgentSlashAction.settings,
  'mcp' => AgentSlashAction.mcp,
  'terminal' => AgentSlashAction.terminal,
  _ => null,
};

List<SlashCommand> agentSlashCommands(L10n l10n, AgentChatView view, {required String agent, bool channels = false}) {
  final caps = view.capabilities;
  final transcript = view.transcript;
  final mode = switch (view.backendId) {
    'claude' => 'permissions',
    'codex' => 'approvals',
    _ => 'mode',
  };
  final own = {
    'new',
    if (caps.canSwitchModel || caps.efforts.isNotEmpty) 'model',
    if (caps.modes.isNotEmpty) mode,
    if (caps.context ||
        caps.compact ||
        caps.weeklyLeft != null ||
        view.backendId == 'acp:agy' ||
        transcript.contextMax != null ||
        transcript.rateLimits.isNotEmpty)
      'context',
    if (caps.goals) 'goal',
    if (caps.compact) 'compact',
    if (caps.init) 'init',
    'status',
    'resume',
    'login',
    if (channels) 'channel',
    'terminal',
    'settings',
    for (final command in caps.commands)
      if (switch (command.name) {
        'cost' || 'usage' || 'agents' || 'mcp' => true,
        'mode' || 'permissions' || 'approvals' => caps.modes.isNotEmpty,
        _ => false,
      })
        command.name,
  };
  final group = l10n.agentSlashGroupApp;
  final preferLocalized = !l10n.localeName.startsWith('en');
  return [
    for (final name in own)
      if (_faceOf(l10n, name) case final face?)
        SlashCommand(name: name, label: face.label, description: face.hint, kind: SlashCommandKind.app, group: group),
    for (final command in caps.commands)
      if (own.contains(command.name))
        SlashCommand(
          name: 'agent:${command.name}',
          label: command.name,
          description: command.description ?? '',
          hint: command.argumentHint,
          kind: SlashCommandKind.host,
          group: agent,
        )
      else
        _agentRow(l10n, command, group: agent, preferLocalized: preferLocalized),
  ];
}

SlashCommand _agentRow(L10n l10n, AgentCommand command, {required String group, required bool preferLocalized}) {
  final face = _faceOf(l10n, command.name);
  final native = command.description?.trim() ?? '';
  final hint = command.argumentHint?.trim();
  return SlashCommand(
    name: command.name,
    label: face?.label ?? command.name,
    description: face != null && (native.isEmpty || (preferLocalized && !_cjk.hasMatch(native))) ? face.hint : native,
    hint: hint == null || hint.isEmpty ? null : hint,
    kind: command.name.startsWith(r'$') ? SlashCommandKind.skill : SlashCommandKind.host,
    group: group,
  );
}

final _cjk = RegExp(r'[㐀-鿿]');

IconData agentSlashIcon(SlashCommand command) => _faceOf(appL10n, command.name)?.icon ?? slashIcon(command);

({String label, String hint, IconData icon})? _faceOf(L10n l10n, String name) => switch (name) {
  'new' => (label: l10n.commonNewChat, hint: l10n.agentSlashNewHint, icon: AppIcons.newChat),
  'clear' => (label: l10n.agentSlashClearLabel, hint: l10n.agentSlashNewHint, icon: AppIcons.clear),
  'login' => (label: l10n.agentSlashLoginLabel, hint: l10n.agentSlashLoginHint, icon: AppIcons.account),
  'channel' => (label: l10n.channelSlashLabel, hint: l10n.channelSlashHint, icon: AppIcons.apiKey),
  'model' => (label: l10n.stateModelLabel, hint: l10n.agentSlashModelHint, icon: AppIcons.model),
  'mode' ||
  'permissions' ||
  'approvals' => (label: l10n.agentControlMode, hint: l10n.agentSlashModeHint, icon: AppIcons.permissions),
  'context' => (label: l10n.agentSlashContextLabel, hint: l10n.agentSlashContextHint, icon: AppIcons.chart),
  'compact' => (label: l10n.stateCompactLabel, hint: l10n.stateCommandCompactDescription, icon: AppIcons.compact),
  'init' => (label: l10n.agentSlashInitLabel, hint: l10n.agentSlashInitHint, icon: AppIcons.instructions),
  'status' => (label: l10n.agentSlashDetailsLabel, hint: l10n.agentSlashDetailsHint, icon: AppIcons.sessionDetails),
  'resume' => (label: l10n.agentBackendHistory, hint: l10n.agentSlashHistoryHint, icon: AppIcons.history),
  'settings' => (label: l10n.agentSettingsTitle, hint: l10n.agentSettingsEntryHint, icon: AppIcons.settings),
  'terminal' => (label: l10n.botsTerminal, hint: l10n.terminalCommandHint, icon: AppIcons.terminal),
  'cost' => (label: l10n.agentCmdCost, hint: l10n.agentCmdCostHint, icon: AppIcons.balance),
  'usage' => (label: l10n.agentCmdUsage, hint: l10n.agentCmdUsageHint, icon: AppIcons.chart),
  'agents' => (label: l10n.agentCmdAgents, hint: l10n.agentCmdAgentsHint, icon: AppIcons.subagents),
  'mcp' => (label: l10n.agentCmdMcp, hint: l10n.agentCmdMcpHint, icon: AppIcons.pluginInventory),
  'review' => (label: l10n.agentCmdReview, hint: l10n.agentCmdReviewHint, icon: AppIcons.pullRequest),
  'security-review' => (
    label: l10n.agentCmdSecurityReview,
    hint: l10n.agentCmdSecurityReviewHint,
    icon: AppIcons.securityWarning,
  ),
  'pr-comments' => (label: l10n.agentCmdPrComments, hint: l10n.agentCmdPrCommentsHint, icon: AppIcons.feedback),
  'memory' => (label: l10n.agentCmdMemory, hint: l10n.agentCmdMemoryHint, icon: AppIcons.bookmark),
  'todos' => (label: l10n.agentCmdTodos, hint: l10n.agentCmdTodosHint, icon: AppIcons.todo),
  'export' => (label: l10n.agentCmdExport, hint: l10n.agentCmdExportHint, icon: AppIcons.exportLog),
  'hooks' => (label: l10n.agentCmdHooks, hint: l10n.agentCmdHooksHint, icon: AppIcons.automation),
  'plugin' => (label: l10n.agentCmdPlugin, hint: l10n.agentCmdPluginHint, icon: AppIcons.plugin),
  'add-dir' => (label: l10n.agentCmdAddDir, hint: l10n.agentCmdAddDirHint, icon: AppIcons.newFolder),
  'diff' => (label: l10n.agentCmdDiff, hint: l10n.agentCmdDiffHint, icon: AppIcons.diff),
  'plan' => (label: l10n.agentCmdPlan, hint: l10n.agentCmdPlanHint, icon: AppIcons.planMode),
  'mention' => (label: l10n.agentCmdMention, hint: l10n.agentCmdMentionHint, icon: AppIcons.mention),
  'undo' => (label: l10n.agentCmdUndo, hint: l10n.agentCmdUndoHint, icon: AppIcons.replay),
  'goal' => (label: l10n.agentCmdGoal, hint: l10n.agentCmdGoalHint, icon: AppIcons.goal),
  'schedule' => (label: l10n.agentCmdSchedule, hint: l10n.agentCmdScheduleHint, icon: AppIcons.scheduled),
  'browser' => (label: l10n.agentCmdBrowser, hint: l10n.agentCmdBrowserHint, icon: AppIcons.browser),
  _ => null,
};
