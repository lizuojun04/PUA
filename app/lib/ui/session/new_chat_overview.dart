import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/models_state.dart';
import '../../state/session_search.dart' show folderLabel;
import '../../state/sessions_state.dart';
import '../../state/workspaces_state.dart';
import '../chat/model_sheet.dart';
import '../chat/new_chat_options.dart';
import '../common/list_page_row.dart';
import '../common/think_glyph.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../workspace/workspace_switcher.dart';
import '../workspace/workspaces_page.dart';
import 'conversation_overview.dart';

void openNewChatDetails(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => AppPage.list(
        title: context.l10n.shellChatDetails,
        subtitle: Text(context.l10n.shellPanelNewChatHint),
        children: const [_NewChatSettings()],
      ),
    ),
  );
}

/// Use the composer's pending choices until the first message creates a session.
class NewChatOverview extends StatelessWidget {
  const NewChatOverview({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.commonNewChat, style: theme.textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                context.l10n.shellPanelNewChatHint,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const _NewChatSettings(),
      ],
    );
  }
}

class _NewChatSettings extends ConsumerWidget {
  const _NewChatSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(activeConnectionProvider).value;
    final catalog = ref.watch(currentModelCatalogProvider);
    final model = ref.watch(pendingModelProvider) ?? catalog?.defaultSelection;
    final workspace = ref.watch(selectedWorkspaceProvider) ?? ref.watch(recentWorkspaceForNewChatProvider);

    final directory = connection?.isLocal == true ? localWorkspaceDir : connection?.workingDirectory;
    final workspaceLabel = workspace != null
        ? workspaceTitle(workspace)
        : folderLabel(directory) ?? l10n.viewEmptyHostDefaultDirectory;

    void pickModel() {
      final scope = ref.read(modelSelectionScopeProvider);
      showModelSheet(
        context,
        current: model,
        onSelected: (selection) {
          if (!context.mounted ||
              !identical(scope, ref.read(modelSelectionScopeProvider)) ||
              ref.read(currentSessionProvider) != null) {
            return;
          }
          ref.read(pendingModelProvider.notifier).select(selection);
        },
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final under = panelValueUnder(context, constraints);
        ListPageRow setting(String title, String value, {IconData? icon, Widget? leading, VoidCallback? onTap}) =>
            ListPageRow(
              icon: icon,
              leading: leading,
              title: title,
              value: under ? null : value,
              subtitle: under ? value : null,
              onTap: onTap,
            );

        return PanelCard(
          children: [
            setting(
              l10n.shellPanelWorkspace,
              workspaceLabel,
              icon: AppIcons.workspace,
              onTap: () => showWorkspaceSheet(
                context,
                onManage: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
              ),
            ),
            setting(l10n.shellPanelModel, modelShortName(model, catalog), icon: AppIcons.model, onTap: pickModel),
            if (model?.reasoningEffort case final effort?)
              setting(
                l10n.engineFieldReasoningEffort,
                effortLabel(effort),
                leading: ThinkGlyph(size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
                onTap: pickModel,
              ),
            NewChatOptions.panel(under: under),
            setting(l10n.shellPanelHost, connection?.label ?? l10n.commonThisPhone, icon: AppIcons.remoteHosts),
          ],
        );
      },
    );
  }
}
