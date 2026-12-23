import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../features/feature_format.dart' show permissionName;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

export 'auto_approve_pill.dart' show AutoApprovePill;

abstract final class PermissionPillMetrics {
  static const height = 34.0;

  static const inset = 10.0;
  static const icon = 16.0;
}

class PermissionPill extends StatelessWidget {
  const PermissionPill({super.key, required this.preset, required this.onTap, this.compact = false});

  final String preset;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final fg = dsh.onWarningContainer;
    final name = permissionName(preset);
    const side = PermissionPillMetrics.inset;
    final glyph = Icon(AppIcons.permissionRisky, size: PermissionPillMetrics.icon, color: fg);
    return Semantics(
      button: true,
      label: l10n.nearbyPermissionPill(name),
      excludeSemantics: true,
      child: Material(
        color: Color.alphaBlend(dsh.warningContainer.withValues(alpha: 0.94), theme.colorScheme.surface),
        shape: compact
            ? CircleBorder(side: BorderSide(color: dsh.warning.withValues(alpha: 0.35), width: 0.5))
            : StadiumBorder(side: BorderSide(color: dsh.warning.withValues(alpha: 0.35), width: 0.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: compact
              ? SizedBox.square(
                  dimension: PermissionPillMetrics.height,
                  child: Center(child: glyph),
                )
              : SizedBox(
                  height: PermissionPillMetrics.height,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: side),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        glyph,
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(color: fg),
                          ),
                        ),
                        const SizedBox(width: 4),
                        SizedBox.square(
                          dimension: PermissionPillMetrics.icon,
                          child: Icon(AppIcons.disclosure, size: 14, color: fg),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class StripRiskChip extends StatefulWidget {
  const StripRiskChip({
    super.key,
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
    this.closes = false,
  });

  factory StripRiskChip.autoApprove(BuildContext context, {Key? key, required VoidCallback onDisable}) =>
      StripRiskChip(
        key: key,
        icon: AppIcons.autoApprove,
        label: context.l10n.chatAutoApproving,
        semanticsLabel: context.l10n.chatAutoApproveCommands,
        onTap: onDisable,
        closes: true,
      );

  factory StripRiskChip.permission(
    BuildContext context, {
    Key? key,
    required String preset,
    required VoidCallback onTap,
  }) => StripRiskChip(
    key: key,
    icon: AppIcons.permissionRisky,
    label: permissionName(preset),
    semanticsLabel: context.l10n.nearbyPermissionPill(permissionName(preset)),
    onTap: onTap,
  );

  final IconData icon;
  final String label;
  final String semanticsLabel;
  final VoidCallback onTap;

  final bool closes;

  static const height = 36.0;

  static const inset = 10.0;
  static const glyph = 16.0;

  static const wordsFor = Duration(seconds: 3);

  @override
  State<StripRiskChip> createState() => _StripRiskChipState();
}

class _StripRiskChipState extends State<StripRiskChip> {
  late final Timer _timer;
  bool _words = true;

  @override
  void initState() {
    super.initState();
    _timer = Timer(StripRiskChip.wordsFor, () {
      if (mounted) setState(() => _words = false);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final fg = dsh.onWarningContainer;
    return Semantics(
      button: true,
      label: widget.semanticsLabel,
      onTapHint: widget.closes ? l10n.commonClose : null,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: Material(
        color: Color.alphaBlend(dsh.warningContainer.withValues(alpha: 0.94), theme.colorScheme.surface),
        shape: StadiumBorder(side: BorderSide(color: dsh.warning.withValues(alpha: 0.35), width: 0.5)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: SizedBox(
            height: StripRiskChip.height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: StripRiskChip.inset),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(widget.icon, size: StripRiskChip.glyph, color: fg),
                  AnimatedSize(
                    duration: AppMotion.of(context, AppMotion.standard),
                    curve: AppMotion.std,
                    child: _words
                        ? Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              widget.label,
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.labelMedium?.copyWith(color: fg),
                            ),
                          )
                        : const SizedBox(height: StripRiskChip.glyph),
                  ),
                  if (widget.closes) ...[
                    const SizedBox(width: 6),
                    Container(
                      width: StripRiskChip.glyph,
                      height: StripRiskChip.glyph,
                      decoration: BoxDecoration(color: fg.withValues(alpha: 0.12), shape: BoxShape.circle),
                      child: Icon(AppIcons.close, size: 12, color: fg),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
