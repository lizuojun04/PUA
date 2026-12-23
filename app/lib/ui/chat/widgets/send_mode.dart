import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/chat_state.dart' show SendMode;
import '../../common/app_sheet.dart';
import '../../common/edge_fade.dart';
import '../../common/pressable.dart';
import '../../common/sheet_title_bar.dart';
import '../../settings/settings_widgets.dart' show SettingsTile;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

const allSendModes = {SendMode.steer, SendMode.interrupt, SendMode.queue};

Future<SendMode?> showSendModeSheet(
  BuildContext context, {
  Set<SendMode> modes = allSendModes,
  VoidCallback? onDictate,
}) => showAppSheet<SendMode>(
  context,
  builder: (sheet) => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(appL10n.chatSendMode),
        SheetGroup(
          margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
          children: [
            for (final (mode, icon, title, subtitle) in [
              (SendMode.steer, AppIcons.steer, appL10n.chatSteer, appL10n.chatSteerHint),
              (SendMode.interrupt, AppIcons.interrupt, appL10n.chatInterruptAndSend, appL10n.chatInterruptHint),
              (SendMode.queue, AppIcons.queued, appL10n.chatQueue, appL10n.chatQueueHint),
            ].where((row) => modes.contains(row.$1)))
              SettingsTile(
                tinted: false,
                chevron: false,
                icon: icon,
                title: title,
                subtitle: subtitle,
                onTap: () => Navigator.pop(sheet, mode),
              ),
            if (onDictate != null)
              SettingsTile(
                tinted: false,
                chevron: false,
                icon: AppIcons.voice,
                title: appL10n.chatDictateMore,
                subtitle: appL10n.chatDictateMoreHint,
                onTap: () {
                  Navigator.pop(sheet);
                  onDictate();
                },
              ),
          ],
        ),
        const SizedBox(height: 20),
      ],
    ),
  ),
);

class SendModeToolbar extends StatelessWidget {
  const SendModeToolbar({super.key, required this.onPick, this.modes = allSendModes, this.onDictate});

  final ValueChanged<SendMode> onPick;

  final Set<SendMode> modes;

  final VoidCallback? onDictate;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final quiet = colors.onSurfaceVariant;
    final items = [
      for (final (mode, icon, label, hint, color) in [
        (SendMode.steer, AppIcons.steer, l10n.chatSteer, l10n.chatSteerHint, colors.primary),
        (SendMode.interrupt, AppIcons.interrupt, l10n.chatInterruptAndSend, l10n.chatInterruptHint, dsh.warning),
        (SendMode.queue, AppIcons.queued, l10n.chatQueue, l10n.chatQueueHint, quiet),
      ])
        if (modes.contains(mode)) (mode.name, icon, label, hint, color, mode == SendMode.steer, () => onPick(mode)),
      if (onDictate case final onDictate?)
        ('dictate', AppIcons.voice, l10n.chatDictateMore, l10n.chatDictateMoreHint, quiet, false, onDictate),
    ];
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Semantics(
        container: true,
        label: l10n.chatSendMode,
        child: GlassSurface(
          key: const ValueKey('send-mode-toolbar'),
          tier: GlassTier.chrome,
          stadium: true,
          padding: const EdgeInsets.all(5),
          child: Material(
            type: MaterialType.transparency,
            child: HorizontalEdgeFade(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    for (final (id, icon, label, hint, iconColor, highlight, onTap) in items)
                      Tooltip(
                        message: hint,
                        child: Semantics(
                          button: true,
                          label: label,
                          hint: hint,
                          excludeSemantics: true,
                          onTap: onTap,
                          child: Pressable(
                            child: InkWell(
                              key: ValueKey('send-mode-$id'),
                              customBorder: const StadiumBorder(),
                              onTap: onTap,
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 36),
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                decoration: highlight
                                    ? ShapeDecoration(
                                        color: colors.primary.withValues(alpha: 0.1),
                                        shape: const StadiumBorder(),
                                      )
                                    : null,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 6,
                                  children: [
                                    Icon(icon, size: 16, color: iconColor),
                                    Text(
                                      label,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: theme.textTheme.labelMedium?.copyWith(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: colors.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
