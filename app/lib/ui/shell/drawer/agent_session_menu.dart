import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';
import '../../common/app_dialog.dart';
import '../../common/app_sheet.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../../workspace/text_prompt.dart';

enum SessionAction { rename, pin, fork, migrate, archive, delete }

Future<SessionAction?> showSessionActions(BuildContext context, AgentSessionSummary session) {
  final l = context.l10n;
  return showAppSheet<SessionAction>(
    context,
    isScrollControlled: true,
    builder: (sheet) {
      Widget row(SessionAction action, IconData icon, String label) {
        final color = action == SessionAction.delete ? DshColors.of(sheet).danger : null;
        return ListTile(
          key: ValueKey('session-${action.name}'),
          leading: Icon(icon, size: 22, color: color),
          title: Text(label, style: TextStyle(color: color)),
          onTap: () => Navigator.pop(sheet, action),
        );
      }

      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeader(session.title.isEmpty ? l.commonNewChat : session.title),
              SheetGroup(
                children: [
                  if (session.actions.contains('rename'))
                    row(SessionAction.rename, AppIcons.rename, l.commonRename)
                  else if (session.renameInCli case final cli?)
                    ListTile(
                      key: const ValueKey('session-cli-rename'),
                      leading: const Icon(AppIcons.rename, size: 22),
                      title: Text(l.agentRenameCli),
                      onTap: () => showAppDialog<void>(
                        context: sheet,
                        builder: (ctx) => AlertDialog(
                          title: Text(l.agentRenameCli),
                          scrollable: true,
                          content: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(l.agentRenameCliHelp),
                              for (final line in [cli.resume, cli.command])
                                Row(
                                  children: [
                                    Expanded(child: SelectableText(line)),
                                    IconButton(
                                      tooltip: l.commonCopy,
                                      icon: const Icon(AppIcons.copy),
                                      onPressed: () => Clipboard.setData(ClipboardData(text: line)),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.commonClose))],
                        ),
                      ),
                    ),
                  row(
                    SessionAction.pin,
                    session.pinned ? AppIcons.pinActive : AppIcons.pin,
                    session.pinned ? l.shellUnpin : l.commonPin,
                  ),
                  if (session.actions.contains('fork')) row(SessionAction.fork, AppIcons.fork, l.agentForkChat),
                  row(SessionAction.migrate, AppIcons.swap, l.agentMigrate),
                  if (session.actions.contains('archived'))
                    row(
                      SessionAction.archive,
                      session.archived ? AppIcons.unarchive : AppIcons.archive,
                      session.archived ? l.agentUnarchive : l.shellArchive,
                    ),
                ],
              ),
              if (session.actions.contains('delete'))
                SheetGroup(children: [row(SessionAction.delete, AppIcons.delete, l.commonDelete)]),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
    },
  );
}

Future<String?> editSessionTitle(BuildContext context, AgentSessionSummary session) => showTextPrompt(
  context,
  title: context.l10n.shellRenameChat,
  initial: session.title,
  hint: context.l10n.shellChatTitle,
  maxLength: 1024,
);

Future<bool?> confirmSessionRemoval(BuildContext context, AgentSessionSummary session) => showAppDialog<bool>(
  context: context,
  builder: (dialog) => AlertDialog(
    title: Text(
      session.title.isEmpty ? context.l10n.commonDelete : session.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    content: Text(context.l10n.agentDeleteBody),
    actions: [
      TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: DshColors.of(dialog).danger),
        onPressed: () => Navigator.pop(dialog, true),
        child: Text(context.l10n.commonDelete),
      ),
    ],
  ),
);
