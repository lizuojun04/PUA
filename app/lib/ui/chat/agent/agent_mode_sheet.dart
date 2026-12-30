import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentOption;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/agent_settings_state.dart';
import '../../common/app_sheet.dart';
import '../../common/fluid_bits.dart';
import '../../common/list_page_row.dart';
import '../../common/risk_notice.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

bool agentModeRisky(String mode) => agentModeIsBypass(mode);

String? agentSafeDefaultMode(List<AgentOption> modes) {
  final preferred = modes.any((o) => o.id == 'default') ? 'default' : 'auto';
  if (modes.any((o) => o.id == preferred)) return preferred;
  final nonBypass = modes.where((o) => !agentModeIsBypass(o.id)).firstOrNull;
  return nonBypass?.id;
}

AgentOption? agentActiveModeOption(AgentChatView view) {
  final modes = view.capabilities.modes;
  final target = view.mode;
  if (target == null || target.isEmpty) return null;
  return modes.where((o) => o.id == target).firstOrNull ?? AgentOption(id: target, label: target);
}

String? agentModeHint(L10n l10n, String? command, String mode) => switch ((command, mode)) {
  ('permissions', 'default') => l10n.agentControlModeDefault,
  ('permissions', 'acceptEdits') => l10n.agentControlModeAcceptEdits,
  ('permissions', 'plan') => l10n.agentControlModePlan,
  ('permissions', 'auto') => l10n.agentControlModeAuto,
  ('permissions', 'dontAsk') => l10n.agentControlModeDontAsk,
  ('permissions', 'bypassPermissions') => l10n.agentControlModeBypass,
  ('approvals', 'read-only') => l10n.agentControlModeReadOnly,
  ('approvals', 'auto') => l10n.agentControlModeWorkspace,
  ('approvals', 'full-access' || 'danger-full-access') => l10n.agentControlModeFullAccess,
  ('approvals', 'plan') => l10n.agentControlModeCodexPlan,
  ('approvals', 'custom') => l10n.agentControlModeCustom,
  ('mode', 'default') => l10n.agentControlModeAgyDefault,
  ('mode', 'accept-edits') => l10n.agentControlModeAcceptEdits,
  ('mode', 'auto') => l10n.agentControlModeAgyAuto,
  ('mode', 'plan') => l10n.agentControlModePlan,
  ('mode', 'bypassPermissions') => l10n.agentControlModeBypass,
  (_, 'default') => l10n.agentControlModeDefault,
  (_, 'bypassPermissions') => l10n.agentControlModeBypass,
  _ => null,
};

String? agentModeSubtitle(L10n l10n, String? command, AgentOption option) {
  final desc = option.description?.trim();
  if (desc != null && desc.isNotEmpty) return desc;
  return agentModeHint(l10n, command, option.id);
}

bool agentShowsMode(AgentChatView view) => view.capabilities.modes.isNotEmpty || view.mode != null;

class AgentPermissionRow extends ConsumerStatefulWidget {
  const AgentPermissionRow({super.key, required this.view});
  final AgentChatView view;

  @override
  ConsumerState<AgentPermissionRow> createState() => _AgentPermissionRowState();
}

class _AgentPermissionRowState extends ConsumerState<AgentPermissionRow> {
  bool _resetting = false;

  Future<void> _resetBypass() async {
    if (_resetting) return;
    Feel.tick();
    final safe = agentSafeDefaultMode(widget.view.capabilities.modes);
    if (safe == null) return;
    setState(() => _resetting = true);
    final error = await pickAgentMode(ref, safe);
    if (!mounted) return;
    setState(() => _resetting = false);
    if (error != null && error.trim().isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error.trim())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final option = agentActiveModeOption(view);
    if (option == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final risky = agentModeIsBypass(option.id);
    return ListPageRow(
      key: const ValueKey('plus-agent-mode'),
      icon: risky ? AppIcons.permissionRisky : AppIcons.permissions,
      title: _modeLabel(l10n, view),
      value: option.label,
      onTap: view.capabilities.modes.isEmpty ? null : () => unawaited(showAgentModeSheet(context)),
      trailing: risky && view.capabilities.modes.any((m) => !agentModeIsBypass(m.id))
          ? IconButton(
              key: const ValueKey('agent-mode-quick-reset'),
              tooltip: l10n.agentControlModeResetBypass,
              onPressed: _resetting ? null : _resetBypass,
              icon: const Icon(AppIcons.close, size: 18),
            )
          : null,
    );
  }
}

Future<void> showAgentModeSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _ModeSheet());

class _ModeSheet extends ConsumerStatefulWidget {
  const _ModeSheet();

  @override
  ConsumerState<_ModeSheet> createState() => _ModeSheetState();
}

class _ModeSheetState extends ConsumerState<_ModeSheet> {
  String? _picked;

  String? _error;

  bool _savingDefault = false;

  Future<void> _pick(String mode, String? current) async {
    if (_picked != null) return;
    if (mode == current) {
      Navigator.of(context).pop();
      return;
    }
    if (agentModeIsBypass(mode) && !await confirmRisk(context, RiskNotices.fullAccess)) return;
    if (!mounted) return;
    Feel.tick();
    setState(() {
      _picked = mode;
      _error = null;
    });
    final error = await pickAgentMode(ref, mode);
    if (!mounted) return;
    if (error != null && error.trim().isNotEmpty) {
      setState(() {
        _picked = null;
        _error = error.trim();
      });
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _saveAsDefault(String backendId, String mode) async {
    if (_savingDefault || _picked != null) return;
    if (agentModeIsBypass(mode) && !await confirmRisk(context, RiskNotices.fullAccess)) return;
    if (!mounted) return;
    Feel.tick();
    setState(() => _savingDefault = true);
    await ref.read(agentChatDefaultsProvider(backendId).notifier).pick(mode: mode);
    if (mounted) setState(() => _savingDefault = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final view = ref.watch(agentChatControlsProvider).view;
    final modes = view.capabilities.modes;
    final asleep = !view.started && view.saved != null;
    final current = _picked ?? view.mode;
    final agent =
        ref.watch(
          agentBackendsProvider.select(
            (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.label,
          ),
        ) ??
        view.backendId;
    final defaults = ref.watch(agentChatDefaultsProvider(view.backendId));
    final startsOn = switch (defaults.mode) {
      final id? => modes.where((o) => o.id == id).firstOrNull?.label ?? id,
      null => l10n.agentSettingsDefaultChoice(agent),
    };
    final canDefault =
        (view.started || asleep) && current != null && current != defaults.mode && _picked == null && !_savingDefault;

    Widget busyGlyph() => AppMotion.fluid(context)
        ? QuietArc(size: 18, color: theme.colorScheme.primary)
        : SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
          );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(_modeLabel(l10n, view)),
            if (asleep)
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 10),
                child: Text(
                  l10n.agentControlModeAsleepHint,
                  key: const ValueKey('agent-mode-asleep-hint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 10),
                child: DecoratedBox(
                  key: const ValueKey('agent-mode-error'),
                  decoration: BoxDecoration(color: dsh.danger.withValues(alpha: 0.10), borderRadius: AppShape.radiusSm),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(AppIcons.error, size: 15, color: dsh.danger),
                        ),
                        Expanded(
                          child: Text(
                            error,
                            style: theme.textTheme.bodySmall?.copyWith(color: dsh.danger, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SheetGroup(
              children: [
                for (final option in modes) ...[
                  if (option.id == 'full-access' && option != modes.first)
                    const Divider(key: ValueKey('agent-full-access-divider'), height: 1),
                  Semantics(
                    selected: option.id == current,
                    inMutuallyExclusiveGroup: true,
                    child: ListPageRow(
                      title: option.group == null ? option.label : '${option.group} · ${option.label}',
                      subtitle: agentModeSubtitle(l10n, view.capabilities.modeCommand, option),
                      subtitleMaxLines: 2,
                      meta: option.reload ? '↻ ${l10n.agentModeReload}' : null,
                      onTap: _picked == null ? () => unawaited(_pick(option.id, current)) : null,
                      trailing: _picked == option.id
                          ? busyGlyph()
                          : option.id == current
                          ? Icon(AppIcons.selected, size: 22, color: theme.colorScheme.primary)
                          : agentModeIsBypass(option.id)
                          ? Icon(AppIcons.permissionRisky, size: 18, color: dsh.warning)
                          : const SizedBox.square(dimension: 22),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l10n.nearbyNewChatDefault(startsOn),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
            ),
            if (canDefault)
              Center(
                child: TextButton(
                  key: const ValueKey('agent-mode-set-default'),
                  onPressed: () => unawaited(_saveAsDefault(view.backendId, current)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.nearbySetAsDefault),
                      const SizedBox(width: 2),
                      const Icon(AppIcons.disclosure, size: 14),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

String _modeLabel(L10n l10n, AgentChatView view) =>
    view.capabilities.primaryLabel('mode') ??
    (view.capabilities.modeCommand == 'mode' ? l10n.agentSessionMode : l10n.agentControlMode);

Future<void> showAgentConfigSheet(BuildContext context) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (_) => Consumer(
    builder: (context, ref, _) {
      final view = ref.watch(agentChatProvider);
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitleBar(context.l10n.agentSessionOptions),
              for (final field in view.capabilities.extraOptions)
                if (field.current case final bool enabled)
                  SwitchListTile(
                    title: Text(field.label),
                    subtitle: field.description == null ? null : Text(field.description!),
                    value: enabled,
                    onChanged: (value) => ref.read(agentChatProvider.notifier).configure(field.id, value),
                  )
                else
                  ExpansionTile(
                    key: ValueKey(field.id),
                    title: Text(field.label),
                    subtitle: Text(
                      [
                        ?field.description,
                        field.options.where((o) => o.id == field.current).firstOrNull?.label ??
                            field.current.toString(),
                      ].join(' · '),
                    ),
                    children: [
                      for (final option in field.options)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 32),
                          title: Text(option.group == null ? option.label : '${option.group} · ${option.label}'),
                          subtitle: option.description == null ? null : Text(option.description!),
                          selected: option.id == field.current,
                          trailing: option.id == field.current ? const Icon(AppIcons.selected) : null,
                          onTap: option.id == field.current
                              ? null
                              : () => ref.read(agentChatProvider.notifier).configure(field.id, option.id),
                        ),
                    ],
                  ),
            ],
          ),
        ),
      );
    },
  ),
);
