import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show PluginBundle;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../plugins/native/native_icons.dart';
import '../../plugins/native/native_state.dart';
import '../../plugins/seams/seams.dart';
import '../../state/android_features.dart';
import '../../state/plugins_state.dart';
import '../../state/slim_mode_state.dart';
import '../common/feature_tile.dart';
import '../agents/team_page.dart';
import '../bots/bots_page.dart';
import '../community/community_page.dart';
import '../cordis/cordis_page.dart';
import '../files/files_page.dart';
import '../forum/forum_home_page.dart';
import '../phone/phone_control_screen.dart';
import '../phone/system_actions_page.dart';
import '../plugins/plugin_detail_sheet.dart';
import '../plugins/plugins_screen.dart';
import '../plugins/seats/plugin_seat_page.dart';
import '../plugins/seats/seat_links.dart';
import '../remote/model_channels_page.dart';
import '../remote/remote_screen.dart';
import '../session/session_artifacts.dart';
import '../session/session_detail_page.dart';
import '../share_code/profile_share_sheet.dart';
import '../shell/session_search_page.dart';
import '../terminal/terminal_page.dart';
import '../theme/app_icons.dart';
import '../web/web_target.dart';
import '../workspace/workspaces_page.dart';
import 'feature_widgets.dart' show openSessionInChat;
import 'jobs_page.dart';
import 'permission_page.dart';
import 'schedules_page.dart';
import 'session_export_page.dart';
import 'skills_page.dart';

typedef FeaturePageBuilder = Widget Function(String? sessionId);

typedef FeatureAction = FutureOr<void> Function(BuildContext context, WidgetRef ref, String? sessionId);

class FeatureItem {
  const FeatureItem({
    required this.id,
    required this._title,
    required this._summary,
    required this.icon,
    this.tile,
    this.native,
    this.action,
    this.web,
    this.needsSession = false,
    this.webInSession = false,
  }) : _localizedTitle = null,
       _localizedSummary = null,
       assert(native != null || action != null || web != null);

  const FeatureItem.localized({
    required this.id,
    required String Function(L10n) title,
    required String Function(L10n) summary,
    required this.icon,
    this.tile,
    this.native,
    this.action,
    this.web,
    this.needsSession = false,
    this.webInSession = false,
  }) : _title = '',
       _summary = '',
       _localizedTitle = title,
       _localizedSummary = summary,
       assert(native != null || action != null || web != null);

  final String id;
  final String _title;
  final String _summary;
  final String Function(L10n)? _localizedTitle;
  final String Function(L10n)? _localizedSummary;

  String get title => _localizedTitle?.call(appL10n) ?? _title;
  String get summary => _localizedSummary?.call(appL10n) ?? _summary;

  String titleIn(L10n l10n) => _localizedTitle?.call(l10n) ?? _title;
  final IconData icon;

  final FeatureKind? tile;

  final FeaturePageBuilder? native;

  final FeatureAction? action;

  final DshWebTarget? web;

  final bool needsSession;

  final bool webInSession;

  bool get hasNative => native != null || action != null;

  bool get webOnly => !hasNative;

  DshWebTarget? webFor(String? sessionId) => webInSession && sessionId != null ? web?.inSession(sessionId) : web;
}

class FeatureSection {
  const FeatureSection(String title, this.items, {this.note, this.id}) : _title = title, _localizedTitle = null;

  const FeatureSection.localized(String Function(L10n) title, this.items, {this.note, this.id})
    : _title = '',
      _localizedTitle = title;

  final String? id;

  final String _title;
  final String Function(L10n)? _localizedTitle;
  String get title => _localizedTitle?.call(appL10n) ?? _title;

  String titleIn(L10n l10n) => _localizedTitle?.call(l10n) ?? _title;
  final List<FeatureItem> items;
  final String? note;
}

String _session(String? id) => id ?? '';

Widget communityPage() =>
    Builder(builder: (context) => CommunityPage(onOpenForum: () => Navigator.of(context).push(ForumHomePage.route())));

void _backToChat(BuildContext context, WidgetRef ref, String? _) =>
    Navigator.of(context).popUntil((route) => route.isFirst);

Future<void> _bundleSheet(BuildContext context, WidgetRef ref, String name) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  List<PluginBundle>? bundles;
  try {
    bundles = await ref.read(installedPluginsProvider.future).timeout(const Duration(seconds: 10));
  } catch (_) {
    bundles = null;
  }
  final bundle = bundles?.where((b) => b.name == name).firstOrNull;
  if (!context.mounted) return;
  if (bundle == null) {
    final l10n = context.l10n;
    messenger?.showSnackBar(
      SnackBar(content: Text(bundles == null ? l10n.commonEngineUnreachable : l10n.catalogHostPluginMissing)),
    );
    return;
  }
  await showBundleSheet(context, bundle);
}

const cotTranslationBundle = '@deepseek-ai/dsh-experimental-cot-translation-bundle';

const settingsFeatureSection = 'settings';

final featureSections = <FeatureSection>[
  FeatureSection.localized((l10n) => l10n.catalogCurrentChat, [
    FeatureItem.localized(
      id: 'session-detail',
      title: (l10n) => l10n.catalogChatDetails,
      summary: (l10n) => l10n.catalogChatDetailsSummary,
      icon: AppIcons.sessionDetails,
      needsSession: true,
      action: (context, ref, id) => SessionDetailPage.open(context, _session(id)),
    ),
    FeatureItem.localized(
      id: 'artifacts',
      title: (l10n) => l10n.catalogArtifacts,
      summary: (l10n) => l10n.catalogArtifactsSummary,
      icon: AppIcons.artifacts,
      needsSession: true,
      native: (id) => SessionArtifactsPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'files',
      title: (l10n) => l10n.catalogFiles,
      summary: (l10n) => l10n.catalogFilesSummary,
      icon: AppIcons.files,
      tile: FeatureKind.files,
      needsSession: true,
      native: (id) => WorkspaceFilesPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'terminal',
      title: (l10n) => l10n.catalogTerminal,
      summary: (l10n) => l10n.catalogTerminalSummary,
      icon: AppIcons.terminal,
      tile: FeatureKind.terminal,
      needsSession: true,
      native: (id) => TerminalPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'export',
      title: (l10n) => l10n.catalogExport,
      summary: (l10n) => l10n.catalogExportSummary,
      icon: AppIcons.exportLog,
      needsSession: true,
      native: (id) => SessionExportPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'jobs',
      title: (l10n) => l10n.catalogJobs,
      summary: (l10n) => l10n.catalogJobsSummary,
      icon: AppIcons.jobs,
      needsSession: true,
      native: (id) => JobsPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'plan-goal',
      title: (l10n) => l10n.catalogPlanGoal,
      summary: (l10n) => l10n.catalogPlanGoalSummary,
      icon: AppIcons.goal,
      needsSession: true,
      action: (context, ref, id) => SessionDetailPage.open(context, _session(id), tab: SessionTab.progress),
    ),
    FeatureItem.localized(
      id: 'skills',
      title: (l10n) => l10n.catalogSkills,
      summary: (l10n) => l10n.catalogSkillsSummary,
      icon: AppIcons.skill,
      needsSession: true,
      native: (id) => SkillsPage(sessionId: _session(id)),
    ),
    FeatureItem.localized(
      id: 'subagents',
      title: (l10n) => l10n.catalogSubagents,
      summary: (l10n) => l10n.catalogSubagentsSummary,
      icon: AppIcons.subagents,
      tile: FeatureKind.subagents,
      needsSession: true,
      action: (context, ref, id) => SessionDetailPage.open(context, _session(id), tab: SessionTab.subagents),
    ),
    FeatureItem.localized(
      id: 'reference',
      title: (l10n) => l10n.catalogReference,
      summary: (l10n) => l10n.catalogReferenceSummary,
      icon: AppIcons.mention,
      action: _backToChat,
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.catalogAutomationSection, [
    FeatureItem.localized(
      id: 'schedules',
      title: (l10n) => l10n.catalogSchedules,
      summary: (l10n) => l10n.catalogSchedulesSummary,
      icon: AppIcons.automation,
      tile: FeatureKind.automation,
      native: (_) => const SchedulesPage(),
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.catalogPlugins, [
    FeatureItem.localized(
      id: 'plugins',
      title: (l10n) => l10n.catalogPlugins,
      summary: (l10n) => l10n.catalogPluginsSummary,
      icon: AppIcons.plugin,
      tile: FeatureKind.plugins,
      native: (_) => const PluginsScreen(),
    ),
    FeatureItem.localized(
      id: 'cordis',
      title: (_) => 'Cordis',
      summary: (l10n) => l10n.catalogCordisSummary,
      icon: AppIcons.cordis,
      native: (id) => CordisPage(sessionId: id),
    ),
    FeatureItem.localized(
      id: 'agent-team',
      title: (l10n) => l10n.catalogAgentTeam,
      summary: (l10n) => l10n.catalogAgentTeamSummary,
      icon: AppIcons.team,
      native: (id) => TeamPage(sessionId: id),
    ),
    FeatureItem.localized(
      id: 'cot-translation',
      title: (l10n) => l10n.catalogCotTranslation,
      summary: (l10n) => l10n.catalogCotTranslationSummary,
      icon: AppIcons.translate,
      action: (context, ref, _) => _bundleSheet(context, ref, cotTranslationBundle),
    ),
    FeatureItem.localized(
      id: 'voice-input',
      title: (l10n) => l10n.catalogVoiceInput,
      summary: (l10n) => l10n.catalogVoiceInputSummary,
      icon: AppIcons.voice,
      action: _backToChat,
      // l10n:keep DSH Web plugin title aliases used for deep-link matching
      web: const DshWebTarget(pluginItem: ['语音输入', 'Voice input']),
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.catalogCommunitySharingSection, [
    FeatureItem.localized(
      id: 'forum',
      title: (l10n) => l10n.catalogForum,
      summary: (l10n) => l10n.catalogForumSummary,
      icon: AppIcons.forum,
      native: (_) => const ForumHomePage(),
    ),
    FeatureItem.localized(
      id: 'community',
      title: (l10n) => l10n.catalogCommunity,
      summary: (l10n) => l10n.catalogCommunitySummary,
      icon: AppIcons.community,
      tile: FeatureKind.community,
      native: (_) => communityPage(),
    ),
    FeatureItem.localized(
      id: 'ds-bot',
      title: (_) => 'DS Bot',
      summary: (l10n) => l10n.catalogBotSummary,
      icon: AppIcons.bot,
      native: (_) => const BotsPage(),
    ),
    FeatureItem.localized(
      id: 'share-profile',
      title: (l10n) => l10n.catalogShareProfile,
      summary: (l10n) => l10n.catalogShareProfileSummary,
      icon: AppIcons.shareConfig,
      action: (context, ref, _) => showShareProfileSheet(context),
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.catalogToolsSection, [
    FeatureItem.localized(
      id: 'search',
      title: (l10n) => l10n.catalogSearch,
      summary: (l10n) => l10n.catalogSearchSummary,
      icon: AppIcons.search,
      action: (context, ref, _) async {
        final id = await showSessionSearch(context);
        if (id != null && context.mounted) {
          openSessionInChat(context, ref, id);
        }
      },
    ),
    FeatureItem.localized(
      id: 'workspaces',
      title: (l10n) => l10n.catalogWorkspaces,
      summary: (l10n) => l10n.catalogWorkspacesSummary,
      icon: AppIcons.workspace,
      tile: FeatureKind.workspace,
      native: (_) => const WorkspacesPage(),
    ),
    FeatureItem.localized(
      id: 'web',
      title: (l10n) => l10n.commonWeb,
      summary: (l10n) => l10n.catalogWebSummary,
      icon: AppIcons.webApp,
      web: const DshWebTarget(),
    ),
  ]),
  FeatureSection.localized((l10n) => l10n.commonSettings, [
    FeatureItem.localized(
      id: 'models',
      title: (l10n) => l10n.catalogModels,
      summary: (l10n) => l10n.catalogModelsSummary,
      icon: AppIcons.providers,
      tile: FeatureKind.models,
      native: (_) => const ModelChannelsPage(),
    ),
    FeatureItem.localized(
      id: 'permission',
      title: (l10n) => l10n.catalogPermission,
      summary: (l10n) => l10n.catalogPermissionSummary,
      icon: AppIcons.permissions,
      native: (id) => PermissionPage(sessionId: id),
    ),
    FeatureItem.localized(
      id: 'phone',
      title: (l10n) => l10n.catalogPhoneControl,
      summary: (l10n) => l10n.catalogPhoneControlSummary,
      icon: AppIcons.phoneControl,
      tile: FeatureKind.phone,
      native: (_) => const PhoneControlScreen(),
    ),
    FeatureItem.localized(
      id: 'remote',
      title: (l10n) => l10n.commonRemoteHost,
      summary: (l10n) => l10n.catalogRemoteSummary,
      icon: AppIcons.remoteHosts,
      native: (_) => const RemoteScreen(),
    ),
  ], id: settingsFeatureSection),
];

final _sectionsWithoutAndroid = <FeatureSection>[
  for (final section in featureSections)
    section.items.any((item) => item.id == 'phone')
        ? FeatureSection.localized(
            section.titleIn,
            [
              for (final item in section.items)
                if (item.id != 'phone')
                  item
                else
                  FeatureItem.localized(
                    id: 'system-actions',
                    title: (l10n) => l10n.catalogSystemActions,
                    summary: (l10n) => l10n.catalogSystemActionsSummary,
                    icon: AppIcons.phoneControl,
                    tile: FeatureKind.phone,
                    native: (_) => const SystemActionsPage(),
                  ),
            ],
            note: section.note,
            id: section.id,
          )
        : section,
];

String get pluginFeatureSection => appL10n.catalogPlugins;

const _communityItems = {'forum', 'community'};

List<FeatureSection> _withoutCommunity(List<FeatureSection> sections) => [
  for (final section in sections)
    if (section.items.any((item) => _communityItems.contains(item.id)))
      FeatureSection.localized(
        section.titleIn,
        [
          for (final item in section.items)
            if (!_communityItems.contains(item.id)) item,
        ],
        note: section.note,
        id: section.id,
      )
    else
      section,
];

final featureSectionsProvider = Provider.autoDispose<List<FeatureSection>>((ref) {
  final base = ref.watch(androidSystemFeaturesProvider) ? featureSections : _sectionsWithoutAndroid;
  final community = ref.watch(slimModeProvider.select((s) => s.shows(SlimFeature.community)));
  final sections = community ? base : _withoutCommunity(base);
  final plan = ref.watch(seatPlanProvider(const SeatRequest(slot: Slots.main, placement: SeatPlacement.page)));
  final items = plan.visible;
  if (items.isEmpty) return sections;
  final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
  final inventory = ref.watch(seatInventoryProvider);
  final panels = [
    for (final item in items)
      pluginPanelFeature(
        item,
        bundles: bundles,
        inventory: inventory,
        owner: item.mode == SeatMode.native ? ref.watch(nativePluginTitleProvider(item.occupant.package)) : null,
      ),
  ];
  return [
    for (final section in sections)
      section.items.any((item) => item.id == 'plugins')
          ? FeatureSection.localized(
              (l10n) => l10n.catalogPlugins,
              [...section.items, ...panels],
              note: section.note,
              id: section.id,
            )
          : section,
  ];
});

FeatureItem pluginPanelFeature(SeatItem item, {List<PluginBundle>? bundles, SeatInventory? inventory, String? owner}) {
  final o = item.occupant;
  final bundle = seatBundleOf(bundles, o.package);
  final title = seatEntryTitle(o, inventory: inventory, bundle: bundle);
  final by = owner ?? bundle?.title() ?? o.package;
  final named = by.trim().isNotEmpty && by != o.package && by != title;
  final native = inventory?.nativePanel(o.package, o.cell);
  final page = SeatRequest(slot: Slots.main, placement: SeatPlacement.page, package: o.package, cell: o.cell);
  return FeatureItem.localized(
    id: 'plugin-panel:${o.package}#${o.cell}',
    title: (_) => title,
    summary: (l10n) => named ? by : l10n.catalogPluginPanel,
    icon: nativeIcon(native?.icon) ?? AppIcons.plugin,
    native: item.mode == SeatMode.webLink ? null : (_) => PluginSeatPage(title: title, request: page),
    web: item.mode == SeatMode.webLink ? seatWebTarget(o, bundle: bundle) : null,
  );
}
