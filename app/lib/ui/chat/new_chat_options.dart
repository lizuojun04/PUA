import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/agent_engine_bar.dart' show showAgentEngineSheet;
import '../../l10n/l10n.dart';
import '../../runtime/runtime_state.dart';
import '../../state/connection_state.dart';
import '../../state/features_state.dart';
import '../../state/models_state.dart' show modelSelectionScopeProvider;
import '../../state/new_chat_modes.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../../state/settings_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../features/feature_format.dart';
import '../features/permission_page.dart' show confirmPermission;
import '../theme/app_icons.dart';
import '../theme/theme.dart' show DshThemeStyle, ThemeEmptyLayout;
import 'empty_actions.dart';

const _itemMaxWidth = 200.0;

String? newChatPresetToApply(List<AgentPresetInfo>? all, String? picked) {
  if (all == null) return picked;
  final presets = newChatPresets(all);
  if (picked != null && presets.any((p) => p.id == picked && p.broken == null)) return picked;
  if (presets.any((p) => p.isDefault)) return null;
  final fallback = defaultPreset(presets);
  return fallback != null && fallback.broken == null ? fallback.id : null;
}

String? newChatPermissionToApply(PermissionState? state, String? picked) {
  if (picked == null || state == null) return picked;
  return state.options.any((o) => o.value == picked) ? picked : null;
}

IconData presetIcon(String id) => switch (id) {
  'standard' => AppIcons.presetStandard,
  'ptc' => AppIcons.presetPtc,
  'minimal' => AppIcons.presetMinimal,
  'cordis' => AppIcons.presetCordis,
  _ => AppIcons.configure,
};

String effectiveNewChatPermission(
  PermissionState state, {
  required bool local,
  required bool autoApprove,
  required bool safeMode,
}) => local && autoApprove && !safeMode ? 'danger-full-access' : state.hostDefault;

String _readEffectivePermission(WidgetRef ref, PermissionState state) => effectiveNewChatPermission(
  state,
  local: ref.read(activeConnectionProvider).value?.isLocal ?? false,
  autoApprove: ref.read(settingsProvider).autoApproveCommands,
  safeMode: ref.read(localRuntimeProvider).status.inSafeMode,
);

class NewChatOptions extends ConsumerWidget {
  const NewChatOptions({super.key, this.folderLabel, this.onFolder}) : panel = false, under = false;

  const NewChatOptions.panel({super.key, required this.under}) : panel = true, folderLabel = null, onFolder = null;

  final bool panel;
  final bool under;

  final String? folderLabel;
  final VoidCallback? onFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final pending = ref.watch(pendingNewChatModesProvider);

    final presets = newChatPresets(ref.watch(agentPresetsProvider).value);
    final fallbackPreset = defaultPreset(presets);
    AgentPresetInfo? shownPreset = fallbackPreset;
    for (final preset in presets) {
      if (preset.id == pending.preset && preset.broken == null) shownPreset = preset;
    }

    final permissions = ref.watch(permissionStateProvider(null)).value;
    final hasPermissions = permissions != null && permissions.options.isNotEmpty;
    final local = ref.watch(activeConnectionProvider.select((c) => c.value?.isLocal ?? false));
    final autoApprove = ref.watch(settingsProvider.select((s) => s.autoApproveCommands));
    final safeMode = ref.watch(localRuntimeProvider.select((s) => s.status.inSafeMode));
    final permission = hasPermissions
        ? pending.permission ??
              effectiveNewChatPermission(permissions, local: local, autoApprove: autoApprove, safeMode: safeMode)
        : null;
    String? permissionLabel;
    if (permissions != null && permission != null) {
      String? hostName;
      for (final option in permissions.options) {
        if (option.value == permission) hostName = option.name;
      }
      permissionLabel = permissionName(permission, hostName);
    }

    Widget item(Key key, IconData icon, String label, String name, VoidCallback onTap) {
      if (panel) {
        return ListPageRow(
          icon: icon,
          title: name,
          value: under ? null : label,
          subtitle: under ? label : null,
          onTap: onTap,
        );
      }
      return ConstrainedBox(
        key: key,
        constraints: const BoxConstraints(maxWidth: _itemMaxWidth),
        child: SetupItem(
          icon: icon,
          label: label,
          semanticsLabel: '$name: $label',
          onTapHint: l10n.viewNewChatChange,
          onTap: onTap,
        ),
      );
    }

    final items = <Widget>[
      if (ref.watch(activeConnectionProvider.select((c) => c.value?.client.canReachAgentBackends ?? false)))
        item(
          const ValueKey('new-chat-engine'),
          AppIcons.engine,
          l10n.agentBackendDsh,
          l10n.agentBackendGroup,
          () => unawaited(showAgentEngineSheet(context)),
        ),
      if ((panel || presets.length > 1) && shownPreset != null)
        item(
          const ValueKey('new-chat-preset'),
          presetIcon(shownPreset.id),
          agentPresetName(shownPreset),
          panel ? l10n.catalogAgentPresets : l10n.featuresAgentPresets,
          () => unawaited(_pickPreset(context, ref)),
        ),
      if (permissionLabel != null)
        item(
          const ValueKey('new-chat-permission'),
          AppIcons.permissions,
          permissionLabel,
          l10n.featuresPermissions,
          () => unawaited(_pickPermission(context, ref)),
        ),
      if (folderLabel != null && onFolder != null)
        item(const ValueKey('new-chat-folder'), AppIcons.folder, folderLabel!, l10n.viewNewChatFolder, onFolder!),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    if (panel) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items);
    final editorial = DshThemeStyle.of(context).emptyState.layout == ThemeEmptyLayout.editorial;
    return Wrap(alignment: editorial ? WrapAlignment.start : WrapAlignment.center, spacing: 2, children: items);
  }

  static bool Function() _owner(WidgetRef ref) {
    final scope = ref.read(modelSelectionScopeProvider);
    return () => identical(ref.read(modelSelectionScopeProvider), scope) && ref.read(currentSessionProvider) == null;
  }

  Future<void> _pickPreset(BuildContext context, WidgetRef ref) async {
    final current = _owner(ref);
    final presets = newChatPresets(ref.read(agentPresetsProvider).value);
    final fallback = defaultPreset(presets);
    if (presets.isEmpty || fallback == null) return;
    final selected = ref.read(pendingNewChatModesProvider).preset ?? fallback.id;
    final pick = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (sheet) => _ChoiceSheet(
        title: sheet.l10n.viewNewChatPresetTitle,
        rows: [
          for (final preset in presets)
            _Choice(
              value: preset.id,
              icon: presetIcon(preset.id),
              title: agentPresetName(preset),
              subtitle: preset.broken != null ? sheet.l10n.viewNewChatUnavailable : agentPresetDescription(preset),
              meta: preset.id == fallback.id ? sheet.l10n.viewNewChatDefault : null,
              enabled: preset.broken == null,
            ),
        ],
        selected: selected,
      ),
    );
    if (pick == null || !context.mounted || !current()) return;
    ref.read(pendingNewChatModesProvider.notifier).selectPreset(pick == fallback.id ? null : pick);
  }

  Future<void> _pickPermission(BuildContext context, WidgetRef ref) async {
    final current = _owner(ref);
    final state = ref.read(permissionStateProvider(null)).value;
    if (state == null || state.options.isEmpty) return;
    final fallback = _readEffectivePermission(ref, state);
    final selected = ref.read(pendingNewChatModesProvider).permission ?? fallback;
    final pick = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (sheet) => _ChoiceSheet(
        title: sheet.l10n.viewNewChatPermissionTitle,
        rows: [
          for (final option in state.options)
            _Choice(
              value: option.value,
              icon: option.value == 'danger-full-access' || option.value == 'auto'
                  ? AppIcons.securityWarning
                  : AppIcons.permissions,
              title: permissionName(option.value, option.name),
              subtitle: permissionHint(option.value, option.description),
              meta: option.value == fallback ? sheet.l10n.viewNewChatDefault : null,
            ),
        ],
        selected: selected,
      ),
    );
    if (pick == null || pick == selected || !context.mounted || !current()) return;
    if (pick != fallback && !await confirmPermission(context, pick)) return;
    if (!context.mounted || !current()) return;
    ref.read(pendingNewChatModesProvider.notifier).selectPermission(pick == fallback ? null : pick);
  }
}

class _Choice {
  const _Choice({
    required this.value,
    required this.icon,
    required this.title,
    this.subtitle,
    this.meta,
    this.enabled = true,
  });

  final String value;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? meta;
  final bool enabled;
}

class _ChoiceSheet extends StatelessWidget {
  const _ChoiceSheet({required this.title, required this.rows, required this.selected});

  final String title;
  final List<_Choice> rows;
  final String selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(title),
              SheetGroup(
                margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                children: [
                  for (final row in rows)
                    ListPageRow(
                      icon: row.icon,
                      title: row.title,
                      subtitle: row.subtitle,
                      subtitleMaxLines: 2,
                      meta: row.meta,
                      trailing: row.value == selected
                          ? Icon(AppIcons.selected, size: 20, color: scheme.primary)
                          : const SizedBox(width: 20),
                      onTap: row.enabled ? () => Navigator.of(context).pop(row.value) : null,
                    ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}
