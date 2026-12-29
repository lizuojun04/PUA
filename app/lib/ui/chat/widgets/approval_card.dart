// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/host_text.dart';
import '../../../l10n/l10n.dart';
import '../../common/fluid_bits.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../tool_view.dart';
import 'chat_card.dart';

typedef ApprovalResponder = Future<void> Function(ApprovalRequest request, ApprovalDecision decision);

typedef ApprovalOptionResponder = Future<void> Function(ApprovalRequest request, AgentPermissionOption option);

class ApprovalCard extends StatefulWidget {
  const ApprovalCard({super.key, required this.request, required this.onRespond, this.onOption, this.view});

  final ApprovalRequest request;
  final ApprovalResponder onRespond;

  final ApprovalOptionResponder? onOption;

  final ToolView? view;

  @override
  State<ApprovalCard> createState() => _ApprovalCardState();
}

enum _ApprovalBusy { reject, allowOnce, option }

class _ApprovalCardState extends State<ApprovalCard> {
  _ApprovalBusy? _busy;

  Future<void> _respond(ApprovalDecision decision) async {
    if (_busy != null) return;
    Feel.tap();
    setState(() => _busy = decision == ApprovalDecision.reject ? _ApprovalBusy.reject : _ApprovalBusy.allowOnce);
    await widget.onRespond(widget.request, decision);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _select(AgentPermissionOption option) async {
    if (_busy != null) return;
    Feel.tap();
    setState(() => _busy = _ApprovalBusy.option);
    try {
      await widget.onOption!(widget.request, option);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  String get _title {
    final name = widget.view?.name ?? widget.request.toolName;
    return switch (name) {
      'bash' || 'pwsh' => appL10n.chatApproveCommand,
      'write' => appL10n.chatApproveWrite,
      'edit' || 'str_replace_editor' => appL10n.chatApproveEdit,
      'web_fetch' => appL10n.chatApproveWebpage,
      'web_search' => appL10n.chatApproveSearch,
      _ => appL10n.chatApproveTool(name),
    };
  }

  String? _reason(String locale) =>
      localizedHostText(widget.request.displayReason, locale: locale, fallback: widget.request.reason);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final view = widget.view;
    final code = view?.command ?? (view?.path == null ? null : view!.path);
    final description = view?.arg('description')?.trim();
    final reason = _reason(l10n.localeName);
    final options = widget.request.agentOptions;
    const button = Size(0, 44);

    return ChatCard(
      icon: AppIcons.approval,
      title: _title,
      tone: ChatCardTone.attention,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(ChatCard.inset, 0, ChatCard.inset, ChatCard.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (description != null && description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(description, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
                ),
              if (code != null && code.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                _CommandWell(text: code.trim(), isCommand: view?.command != null),
              ],
              if (reason != null) ...[
                const SizedBox(height: 8),
                Text(
                  reason,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              ],
              const SizedBox(height: 16),
              if (options.isNotEmpty && widget.onOption != null)
                for (final option in options)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                        key: ValueKey('approval-option-${option.id}'),
                        onPressed: _busy == null ? () => _select(option) : null,
                        child: Text(option.label.isEmpty ? option.id : option.label),
                      ),
                    ),
                  )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy == null ? () => _respond(ApprovalDecision.reject) : null,
                        style: OutlinedButton.styleFrom(
                          minimumSize: button,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          side: BorderSide(color: colors.outline.withValues(alpha: 0.5)),
                        ),
                        child: _BusySwap(busy: _busy == _ApprovalBusy.reject, child: Text(l10n.chatDecline)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _busy == null ? () => _respond(ApprovalDecision.allowOnce) : null,
                        style: FilledButton.styleFrom(
                          minimumSize: button,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: _BusySwap(
                          busy: _busy == _ApprovalBusy.allowOnce,
                          color: colors.onPrimary,
                          child: Text(l10n.chatAllowOnce),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommandWell extends StatelessWidget {
  const _CommandWell({required this.text, required this.isCommand});

  final String text;
  final bool isCommand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final guardedWallpaper = DshSurfaces.maybeOf(context)?.wallpaperGuarded ?? false;
    final dark = theme.brightness == Brightness.dark;
    final style = AppType.mono(color: dsh.codeWellFg);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: guardedWallpaper ? colors.onSurface.withValues(alpha: 0.045) : dsh.codeWellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusSm,
          side: BorderSide(
            color: guardedWallpaper ? colors.onSurface.withValues(alpha: dark ? 0.12 : 0.10) : dsh.codeWellBorder,
            width: 0.5,
          ),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 148),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: SizedBox(
            width: double.infinity,
            child: SelectableText.rich(
              TextSpan(
                children: [
                  if (isCommand)
                    TextSpan(
                      text: r'$ ',
                      style: style.copyWith(color: dsh.lineNumberFg),
                    ),
                  TextSpan(text: displayPathIfPath(text, isCommand)),
                ],
              ),
              style: style,
            ),
          ),
        ),
      ),
    );
  }

  static String displayPathIfPath(String text, bool isCommand) => isCommand ? text : displayPath(text);
}

class _BusySwap extends StatelessWidget {
  const _BusySwap({required this.busy, required this.child, this.color});

  final bool busy;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.quick),
      child: busy
          ? AppMotion.fluid(context)
                ? QuietArc(key: const ValueKey('busy'), size: 16, color: color ?? Theme.of(context).colorScheme.primary)
                : SizedBox.square(
                    key: const ValueKey('busy'),
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: color),
                  )
          : KeyedSubtree(key: const ValueKey('idle'), child: child),
    );
  }
}
