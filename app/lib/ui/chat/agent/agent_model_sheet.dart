import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/agent_settings_state.dart';
import '../../common/app_sheet.dart';
import '../../common/segmented_pill.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/smooth_size.dart';
import '../../remote/agent_settings_page.dart';
import '../../remote/channels/agent_route_chip.dart';
import '../../remote/channels/channel_bits.dart' show agentHasChannels;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../composer.dart' show Composer;
import '../model_sheet.dart' show ComposerFootPill, ModelCardGrid, effortLabel;

String? agentShortModel(String? id) => id?.split('/').last.replaceFirst(RegExp(r'-\d{8}$'), '');

({String name, String? effort}) _modelLabel(L10n l10n, AgentChatView view) {
  final caps = view.capabilities;
  final model = view.model;
  final name =
      caps.models.where((o) => o.id == model).firstOrNull?.label ??
      agentShortModel(model) ??
      (caps.models.isEmpty || !view.started ? l10n.agentModelDefault : l10n.viewModelSelect);
  final effort = switch (view.effort) {
    final id? => effortLabel(id, caps.efforts.where((o) => o.id == id).firstOrNull?.label),
    null => null,
  };
  return (name: name, effort: effort);
}

class AgentModelChip extends ConsumerWidget {
  const AgentModelChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final (name: label, :effort) = _modelLabel(l10n, ref.watch(agentChatControlsProvider).view);
    final theme = Theme.of(context);
    final em = MediaQuery.textScalerOf(context).scale(13);
    void open() => unawaited(showAgentModelSheet(context));
    return GlassSurface(
      tier: GlassTier.chrome,
      style: DshThemeStyle.of(context).headerGlass(theme.colorScheme),
      stadium: true,
      grouped: true,
      onTap: open,
      child: Semantics(
        label: [
          l10n.viewModelLabel(label),
          if (effort != null) l10n.viewModelEffortLabel(effort),
        ].join(l10n.viewListSeparator),
        button: true,
        onTap: open,
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(17, 0, 8, 0),
            child: SmoothSize(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.std,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                      child: ConstrainedBox(
                        key: ValueKey('$label\u0000$effort'),
                        constraints: BoxConstraints(maxWidth: em * 10),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: label),
                              if (effort != null)
                                TextSpan(
                                  text: ' · $effort',
                                  style: TextStyle(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                  Icon(AppIcons.expand, size: 16, color: theme.colorScheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAgentModelSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _ModelSheet());

class _ModelSheet extends ConsumerStatefulWidget {
  const _ModelSheet();

  @override
  ConsumerState<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends ConsumerState<_ModelSheet> {
  String? _model;

  (String?,)? _effort;

  Timer? _close;

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  Future<void> _pickModel(String id) async {
    Feel.tick();
    setState(() => _model = id);
    await pickAgentModel(ref, id);
    if (mounted) setState(() => _model = null);
  }

  Future<void> _pickEffort(String? effort) async {
    setState(() => _effort = (effort,));
    _close?.cancel();
    final settle = AppMotion.reduced(context) ? Duration.zero : AppMotion.standard + const Duration(milliseconds: 120);
    _close = Timer(settle, () {
      if (mounted) Navigator.of(context).maybePop();
    });
    await pickAgentEffort(ref, effort);
    if (mounted) setState(() => _effort = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (:view, :unknown) = ref.watch(agentChatControlsProvider);
    final caps = view.capabilities;
    final agent =
        ref.watch(
          agentBackendsProvider.select(
            (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.label,
          ),
        ) ??
        view.backendId;
    final routes = ref.watch(
      agentBackendsProvider.select(
        (s) => agentHasChannels(s.value?.backends.where((b) => b.id == view.backendId).firstOrNull),
      ),
    );
    final models = caps.models.isNotEmpty
        ? caps.models
        : [if (view.model case final id?) AgentOption(id: id, label: agentShortModel(id) ?? id)];
    final model = _model ?? view.model;
    final efforts = caps.efforts;
    final effort = _effort == null ? view.effort : _effort!.$1;
    const inset = SheetTitleBar.inset;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitleBar(l10n.viewModelSelect),
            if (routes)
              Padding(
                padding: const EdgeInsets.fromLTRB(inset, 0, inset, 8),
                child: Row(
                  spacing: 8,
                  children: [
                    Text(
                      l10n.channelCurrent,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                    ),
                    Flexible(child: AgentRouteChip(backendId: view.backendId, height: 28)),
                  ],
                ),
              ),
            if (unknown || (caps.models.isEmpty && efforts.isEmpty))
              Padding(
                padding: const EdgeInsets.fromLTRB(inset, 4, inset, 4),
                child: Text(
                  unknown ? l10n.agentModelLater(agent) : l10n.agentModelOwn(agent),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                ),
              ),
            if (models.isNotEmpty) ...[
              SheetSectionLabel(agent),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: inset),
                child: ModelCardGrid<String>(
                  entries: [
                    for (final option in models)
                      (
                        value: option.id,
                        key: ValueKey(option.id),
                        name: option.label,
                        description: switch (option.description?.trim()) {
                          final text? when text.isNotEmpty => text,
                          _ => null,
                        },
                      ),
                  ],
                  selected: model == null ? null : ValueKey(model),
                  onPick: caps.models.isEmpty
                      ? null
                      : (id) {
                          if (id != model) unawaited(_pickModel(id));
                        },
                ),
              ),
            ],
            if (efforts.isNotEmpty) ...[
              if (models.isNotEmpty) const SizedBox(height: 16),
              SheetSectionLabel(l10n.viewModelEffort),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: inset),
                child: SegmentedPill<String?>(
                  height: 40,
                  segments: [
                    PillSegment(null, l10n.commonDefault),
                    for (final e in efforts) PillSegment(e.id, effortLabel(e.id, e.label)),
                  ],
                  selected: efforts.any((e) => e.id == effort) ? effort : null,
                  onChanged: (next) => unawaited(_pickEffort(next)),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Center(
              child: TextButton(
                onPressed: () => unawaited(Navigator.of(context).push(AgentSettingsPage.route(view.backendId))),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.agentSettingsTitle),
                    const SizedBox(width: 2),
                    const Icon(AppIcons.disclosure, size: 14),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AgentComposerModelPill extends ConsumerWidget {
  const AgentComposerModelPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final (:name, :effort) = _modelLabel(l10n, ref.watch(agentChatControlsProvider).view);
    return ComposerFootPill(
      label: effort == null ? name : '$name $effort',
      semanticsLabel: [
        l10n.viewModelLabel(name),
        if (effort != null) l10n.viewModelEffortLabel(effort),
      ].join(l10n.viewListSeparator),
      onTap: () {
        Composer.prepareFooterAction(context);
        unawaited(showAgentModelSheet(context));
      },
    );
  }
}
