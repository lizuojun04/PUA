import '../../../desktop/platform.dart';
import '../../../l10n/l10n.dart';

typedef Label = String Function(L10n l10n);

enum Freq {
  high(5),
  medium(2),
  low(0);

  const Freq(this.bonus);

  final int bonus;
}

enum SpotCondition {
  localHost,

  phoneControlOn,

  nativeUi,

  engineField,

  openChat,

  animationsOn,

  workshopBuilt,

  petsShown,

  communityShown;

  String label(L10n l10n) => switch (this) {
    localHost => l10n.searchNeedsLocal,
    phoneControlOn => l10n.searchNeedsPhoneControl,
    nativeUi => l10n.searchNeedsNativeUi,
    engineField => l10n.searchNeedsEngineField,
    openChat => l10n.searchNeedsChat,
    animationsOn => l10n.searchNeedsAnimations,
    workshopBuilt => l10n.searchNeedsWorkshop,
    petsShown || communityShown => l10n.searchNeedsSlimShown,
  };
}

enum SettingsPageId {
  hub,
  models,
  permission,
  personalization,
  replyPrefs,
  agentPresets,
  phone,
  phoneAppRules,
  phoneAlwaysAllow,
  phoneAndroidShell,
  phoneDnd,
  phoneSkills,
  phoneUnlocks,
  systemActions,
  linuxEnvironment,
  webSearch,
  media,
  plugins,
  appearance,
  pets,
  interface,
  notifications,
  voice,
  voiceReading,
  performance,
  background,
  systemAccess,
  privacy,
  sharedLinks,
  engine,
  remote,
  engineParams,
  subagent,
  agentLoop,
  shell,
  pluginInventory,
  allFeatures,
  diagnostics,
  about,
  account,
}

class SpotField {
  const SpotField(this.namespaces, this.key);

  final List<String> namespaces;
  final String key;

  bool matches(String ns, List<String> path) => path.length == 1 && path.single == key && namespaces.contains(ns);
}

class SettingsPageMeta {
  SettingsPageMeta(
    this.id, {
    required this.title,
    this.parent = SettingsPageId.hub,
    this.group,
    this.keywords,
    this.ohosKeywords,
    this.freq = Freq.low,
    this.links = const [],
    this.condition,
    this.row = true,
    this.androidOnly = false,
    this.ohosOnly = false,
    this.iosToo = false,
  });

  final SettingsPageId id;
  final Label title;

  final SettingsPageId? parent;

  final Label? group;

  final Label? keywords;

  final Label? ohosKeywords;
  final Freq freq;

  final List<String> links;
  final SpotCondition? condition;

  final bool row;

  final bool androidOnly;

  final bool ohosOnly;
  final bool iosToo;

  late final SettingSpot entry = SettingSpot(
    'page:${id.name}',
    page: parent ?? SettingsPageId.hub,
    title: title,
    group: group,
    keywords: keywords,
    ohosKeywords: ohosKeywords,
    freq: freq,
    opens: id,
    condition: condition,
    androidOnly: androidOnly,
    ohosOnly: ohosOnly,
    iosToo: iosToo,
  );
}

class SettingSpot {
  const SettingSpot(
    this.id, {
    required this.page,
    required this.title,
    this.group,
    this.keywords,
    this.ohosKeywords,
    this.freq = Freq.low,
    this.link,
    this.condition,
    this.opens,
    this.field,
    this.altTitle,
    this.ohosTitle,
    this.androidOnly = false,
    this.ohosOnly = false,
    this.iosToo = false,
    this.iosLacks = false,
  });

  final String id;

  final SettingsPageId page;
  final Label title;

  final Label? group;

  final Label? keywords;

  final Label? ohosKeywords;
  final Freq freq;

  final String? link;
  final SpotCondition? condition;

  final SettingsPageId? opens;

  final SpotField? field;

  final Label? altTitle;

  final Label? ohosTitle;

  Label titleOn({required bool harmony}) => harmony ? ohosTitle ?? title : title;

  final bool androidOnly;

  final bool ohosOnly;

  final bool iosToo;

  final bool iosLacks;

  bool get isEntry => opens != null;
}

abstract final class SettingsIndex {
  static final Map<SettingsPageId, SettingsPageMeta> pages = {for (final p in _pages) p.id: p};

  static final List<SettingSpot> rows = List.unmodifiable(_rows);

  static final List<SettingSpot> spots = [
    for (final p in _pages)
      if (p.parent != null) p.entry,
    ..._rows,
  ];

  static final Map<String, SettingSpot> _byId = {for (final s in spots) s.id: s};

  static SettingsPageMeta page(SettingsPageId id) => pages[id]!;

  static SettingSpot? spot(String id) => _byId[id];

  static SettingSpot entry(SettingsPageId id) => pages[id]!.entry;

  static Iterable<SettingSpot> on(SettingsPageId page) => spots.where((s) => s.page == page);

  static SettingsPageMeta? pageForLink(String id) => _pages.where((p) => p.links.contains(id)).firstOrNull;

  static SettingSpot? spotForLink(String id) => _rows.where((s) => s.link == id).firstOrNull;

  static SettingSpot? forField(String ns, List<String> path) =>
      _rows.where((s) => s.field?.matches(ns, path) ?? false).firstOrNull;

  static Set<String> get linkIds => {for (final p in _pages) ...p.links, for (final s in _rows) ?s.link};

  static bool androidOnly(SettingSpot spot) => spot.androidOnly || chain(spot.page).any((p) => page(p).androidOnly);

  static bool androidOnlyLink(String id, {bool ios = false}) {
    final spot = pageForLink(id)?.entry ?? spotForLink(id);
    return spot != null && (androidOnly(spot) && !(ios && spot.iosToo) || ios && spot.iosLacks);
  }

  static bool ohosOnlyLink(String id) => pageForLink(id)?.ohosOnly ?? false;

  static String ohosLink(String id) => _ohosLinks[id] ?? id;

  static const _ohosLinks = {
    'phone': 'system-actions',
    'phone-unlocks': 'system-actions',
    'phone-confirm': 'permission',
  };

  static List<SettingsPageId> chain(SettingsPageId id) {
    final out = <SettingsPageId>[];
    SettingsPageId? at = id;
    while (at != null) {
      out.insert(0, at);
      at = pages[at]!.parent;
    }
    return out;
  }

  static List<String> trail(SettingSpot spot, L10n l10n) => [
    for (final p in chain(spot.isEntry ? spot.opens! : spot.page)) page(p).title(l10n),
    if (!spot.isEntry) spot.title(l10n),
  ];

  static List<String> path(SettingSpot spot, L10n l10n) {
    final pages = chain(spot.isEntry ? spot.opens! : spot.page);
    final out = <String>[];
    for (final (i, p) in pages.indexed) {
      out.add(page(p).title(l10n));
      if (i == 0) {
        final group = pages.length > 1 ? page(pages[1]).group : spot.group;
        if (group != null) out.add(group(l10n));
      }
    }
    return out;
  }
}

SettingSpot pluginFormSpot(String ns, String Function(L10n l10n) title) => SettingSpot(
  '$pluginFormPrefix$ns',
  page: SettingsPageId.engineParams,
  title: title,
  condition: SpotCondition.engineField,
);

const pluginFormPrefix = 'plugin:';

String _ai(L10n l) => l.hubGroupAi;
String _abilities(L10n l) => l.hubGroupCapabilities;
String _look(L10n l) => l.hubSettingsAppearance;
String _general(L10n l) => l.hubGroupGeneral;
String _hosts(L10n l) => l.hubGroupHosts;
String _help(L10n l) => l.hubGroupHelp;

final _pages = <SettingsPageMeta>[
  SettingsPageMeta(SettingsPageId.hub, title: (l) => l.commonSettings, parent: null, links: const ['settings']),
  SettingsPageMeta(
    SettingsPageId.models,
    title: (l) => l.hubSettingsProviders,
    group: _ai,
    keywords: (l) => '${l.searchKwModels} ${l.searchKwAgentChannels}',
    freq: Freq.medium,
    row: false,
    links: const ['models'],
  ),
  SettingsPageMeta(
    SettingsPageId.permission,
    title: (l) => l.featuresPermissions,
    group: _ai,
    keywords: (l) => l.searchKwPermission,
    freq: Freq.medium,
    links: const ['permission'],
  ),
  SettingsPageMeta(
    SettingsPageId.personalization,
    title: (l) => l.hubPersonalization,
    group: _ai,
    keywords: (l) => l.searchKwPersonalization,
    links: const ['personalization'],
  ),
  SettingsPageMeta(
    SettingsPageId.replyPrefs,
    title: (l) => l.hubSettingsPreferences,
    parent: SettingsPageId.personalization,
    keywords: (l) => l.searchKwReplyPrefs,
    condition: SpotCondition.localHost,
  ),
  SettingsPageMeta(
    SettingsPageId.agentPresets,
    title: (l) => l.featuresAgentPresets,
    parent: SettingsPageId.personalization,
    keywords: (l) => l.searchKwAgentPresets,
    links: const ['agent-presets'],
  ),
  SettingsPageMeta(
    SettingsPageId.phone,
    title: (l) => l.phoneControlTitle,
    group: _abilities,
    keywords: (l) => l.searchKwPhone,
    freq: Freq.medium,
    links: const ['phone'],
    androidOnly: true,
    iosToo: true,
  ),
  SettingsPageMeta(
    SettingsPageId.systemActions,
    title: (l) => l.systemActionsTitle,
    group: _abilities,
    keywords: (l) => l.searchKwSystemActions,
    freq: Freq.medium,
    links: const ['system-actions'],
    ohosOnly: true,
  ),
  SettingsPageMeta(
    SettingsPageId.linuxEnvironment,
    title: (l) => l.linuxTitle,
    group: _abilities,
    keywords: (l) => l.searchKwLinux,
    freq: Freq.low,
    links: const ['linux'],
    ohosOnly: true,
  ),
  SettingsPageMeta(
    SettingsPageId.phoneAppRules,
    title: (l) => l.phoneAppRulesTitle,
    parent: SettingsPageId.phone,
    keywords: (l) => l.searchKwAppRules,
  ),
  SettingsPageMeta(
    SettingsPageId.phoneAlwaysAllow,
    title: (l) => l.phoneAlwaysAllowTitle,
    parent: SettingsPageId.phone,
    keywords: (l) => l.phoneAlwaysAllowSwitchHint,
  ),
  SettingsPageMeta(
    SettingsPageId.phoneAndroidShell,
    title: (l) => l.androidShellTitle,
    parent: SettingsPageId.phone,
    keywords: (l) => l.androidShellEntryHint,
  ),
  SettingsPageMeta(
    SettingsPageId.phoneDnd,
    title: (l) => l.phoneDndTitle,
    parent: SettingsPageId.phone,
    keywords: (l) => l.searchKwDnd,
    condition: SpotCondition.phoneControlOn,
  ),
  SettingsPageMeta(
    SettingsPageId.phoneSkills,
    title: (l) => l.phoneSkillsTitle,
    parent: SettingsPageId.phone,
    keywords: (l) => l.searchKwPhoneSkills,
    condition: SpotCondition.phoneControlOn,
  ),
  SettingsPageMeta(
    SettingsPageId.phoneUnlocks,
    title: (l) => l.phoneUnlockTitle,
    parent: SettingsPageId.phone,
    keywords: (l) => l.searchKwPhoneUnlock,
    links: const ['phone-unlocks'],
  ),
  SettingsPageMeta(
    SettingsPageId.webSearch,
    title: (l) => l.engineSearchTitle,
    group: _abilities,
    keywords: (l) => l.searchKwWebSearch,
    freq: Freq.medium,
    links: const ['web-search'],
  ),
  SettingsPageMeta(
    SettingsPageId.media,
    title: (l) => l.mediaSettingsTitle,
    group: _abilities,
    keywords: (l) => l.searchKwMediaGeneration,
    freq: Freq.medium,
    links: const ['media'],
  ),
  SettingsPageMeta(
    SettingsPageId.plugins,
    title: (l) => l.hubPlugins,
    group: _abilities,
    keywords: (l) => l.searchKwPlugins,
    freq: Freq.medium,
    links: const ['plugins'],
  ),
  SettingsPageMeta(
    SettingsPageId.appearance,
    title: (l) => l.pluginsTheme,
    group: _look,
    keywords: (l) => l.searchKwTheme,
    freq: Freq.medium,
    links: const ['appearance'],
  ),
  SettingsPageMeta(
    SettingsPageId.pets,
    title: (l) => l.botsPets,
    group: _look,
    keywords: (l) => l.searchKwPets,
    ohosKeywords: (l) => l.harmonyKwPets,
    freq: Freq.medium,
    links: const ['pets'],
    condition: SpotCondition.petsShown,
  ),
  SettingsPageMeta(
    SettingsPageId.interface,
    title: (l) => l.hubSettingsInterface,
    group: _general,
    keywords: (l) => l.searchKwInterface,
    links: const ['interface'],
  ),
  SettingsPageMeta(
    SettingsPageId.notifications,
    title: (l) => l.pluginsNotifications,
    group: _general,
    keywords: (l) => l.searchKwNotifications,
    freq: Freq.medium,
    links: const ['notifications'],
  ),
  SettingsPageMeta(
    SettingsPageId.voice,
    title: (l) => l.voiceSettingsTitle,
    group: _general,
    keywords: (l) => l.searchKwVoice,
    ohosKeywords: (l) => l.harmonyKwVoice,
    links: const ['voice'],
  ),
  SettingsPageMeta(
    SettingsPageId.voiceReading,
    title: (l) => l.speechVoiceTitle,
    parent: SettingsPageId.voice,
    keywords: (l) => l.searchKwVoiceReading,
    links: const ['voice-reading'],
  ),
  SettingsPageMeta(
    SettingsPageId.performance,
    title: (l) => l.performanceTitle,
    group: _general,
    keywords: (l) => l.searchKwPerformance,
    links: const ['performance'],
  ),
  SettingsPageMeta(
    SettingsPageId.background,
    title: (l) => l.phoneEngineKeepAlive,
    group: _general,
    keywords: (l) => l.searchKwBackground,
    ohosKeywords: (l) => l.harmonyKwBackground,
    freq: Freq.medium,
    links: const ['background'],
  ),
  SettingsPageMeta(
    SettingsPageId.systemAccess,
    title: (l) => l.accessPageTitle,
    group: _general,
    keywords: (l) => l.searchKwSystemAccess,
    ohosKeywords: (l) => l.harmonyKwSystemAccess,
    freq: Freq.medium,
    links: const ['system-permissions'],
  ),
  SettingsPageMeta(
    SettingsPageId.privacy,
    title: (l) => l.hubPrivacy,
    group: _general,
    keywords: (l) => l.searchKwPrivacy,
    links: const ['privacy'],
  ),
  SettingsPageMeta(
    SettingsPageId.sharedLinks,
    title: (l) => l.remoteHostedMyLinks,
    parent: SettingsPageId.privacy,
    keywords: (l) => l.searchKwSharedLinks,
    links: const ['shared-links'],
  ),
  SettingsPageMeta(
    SettingsPageId.engine,
    title: (l) => l.hubSettingsEngine,
    group: _hosts,
    keywords: (l) => l.searchKwEngine,
    freq: Freq.medium,
    links: const ['engine'],
  ),
  SettingsPageMeta(
    SettingsPageId.remote,
    title: (l) => l.commonRemoteHost,
    group: _hosts,
    keywords: (l) => l.searchKwRemote,
    freq: Freq.medium,
    links: const ['remote'],
  ),
  SettingsPageMeta(
    SettingsPageId.engineParams,
    title: (l) => l.engineSettingsTitle,
    group: _hosts,
    keywords: (l) => l.searchKwEngineParams,
    links: const ['engine-settings'],
  ),
  SettingsPageMeta(
    SettingsPageId.subagent,
    title: (l) => l.engineSubagentTitle,
    parent: SettingsPageId.engineParams,
    keywords: (l) => l.searchKwSubagent,
    links: const ['subagent-settings'],
  ),
  SettingsPageMeta(
    SettingsPageId.agentLoop,
    title: (l) => l.engineAgentLoopTitle,
    parent: SettingsPageId.engineParams,
    keywords: (l) => l.searchKwAgentLoop,
    links: const ['agent-loop'],
  ),
  SettingsPageMeta(
    SettingsPageId.shell,
    title: (l) => l.engineShellTitle,
    parent: SettingsPageId.engineParams,
    keywords: (l) => l.searchKwShell,
    links: const ['shell-settings'],
  ),
  SettingsPageMeta(
    SettingsPageId.pluginInventory,
    title: (l) => l.engineSettingsPluginInventory,
    parent: SettingsPageId.engineParams,
    keywords: (l) => l.searchKwPluginInventory,
    links: const ['plugin-inventory'],
  ),
  SettingsPageMeta(
    SettingsPageId.allFeatures,
    title: (l) => l.hubSettingsAllFeatures,
    keywords: (l) => l.searchKwAllFeatures,
    links: const ['all-features'],
    row: false,
  ),
  SettingsPageMeta(
    SettingsPageId.diagnostics,
    title: (l) => l.phoneEngineDiagnostics,
    group: _help,
    keywords: (l) => l.searchKwDiagnostics,
    links: const ['diagnostics'],
  ),
  SettingsPageMeta(
    SettingsPageId.about,
    title: (l) => l.hubAbout,
    group: _help,
    keywords: (l) => l.searchKwAbout,
    links: const ['about'],
  ),
  SettingsPageMeta(
    SettingsPageId.account,
    row: false,
    title: (l) => l.engineAccountTitle,
    keywords: (l) => l.searchKwAccount,
    freq: Freq.medium,
    links: const ['account'],
  ),
];

abstract final class Spots {
  static final desktopScale = SettingSpot(
    'desktop-scale',
    page: SettingsPageId.hub,
    group: _look,
    title: (l) => l.desktopScale,
    keywords: (l) => l.desktopScaleKeywords,
  );
  static final wheelSpeed = SettingSpot(
    'wheel-speed',
    page: SettingsPageId.hub,
    group: _look,
    title: (l) => l.wheelSpeed,
    keywords: (l) => l.wheelSpeedKeywords,
  );
  static final chatTextSize = SettingSpot(
    'chat-text-size',
    page: SettingsPageId.hub,
    group: _look,
    title: (l) => l.hubSettingsChatTextSize,
    keywords: (l) => l.searchKwTextSize,
    freq: Freq.medium,
    link: 'chat-text-size',
  );
  static final foldTurns = SettingSpot(
    'fold-turns',
    page: SettingsPageId.hub,
    group: _look,
    title: (l) => l.hubSettingsCollapseSteps,
    keywords: (l) => l.searchKwFoldTurns,
  );
  static final language = SettingSpot(
    'language',
    page: SettingsPageId.hub,
    group: _general,
    title: (l) => l.localeTitle,
    keywords: (l) => l.searchKwLanguage,
  );
  static final askAi = SettingSpot(
    'ask-ai',
    page: SettingsPageId.hub,
    group: _help,
    title: (l) => l.askAiHelpTitle,
    keywords: (l) => l.searchKwHelp,
    condition: SpotCondition.nativeUi,
  );
  static final community = SettingSpot(
    'community',
    page: SettingsPageId.hub,
    group: _help,
    title: (l) => l.hubSettingsCommunity,
    keywords: (l) => l.searchKwCommunity,
    condition: SpotCondition.communityShown,
  );

  static final agents = SettingSpot(
    'agents',
    page: SettingsPageId.hub,
    group: _ai,
    title: (l) => l.agentsTitle,
    keywords: (l) => l.searchKwAgents,
  );

  static final addProvider = SettingSpot(
    'add-provider',
    page: SettingsPageId.models,
    title: (l) => l.engineProviderAdd,
    keywords: (l) => l.searchKwAddProvider,
  );

  static final permissionCurrent = SettingSpot(
    'permission-current',
    page: SettingsPageId.permission,
    title: (l) => l.featuresCurrentChat,
    keywords: (l) => l.searchKwPermissionCurrent,
    condition: SpotCondition.openChat,
  );
  static final permissionDefault = SettingSpot(
    'permission-default',
    page: SettingsPageId.permission,
    title: (l) => l.featuresNewChatDefault,
    keywords: (l) => l.searchKwPermissionDefault,
    freq: Freq.medium,
    link: 'permission-default',
  );
  static final phoneFiles = SettingSpot(
    'phone-files',
    page: SettingsPageId.permission,
    title: (l) => l.hubSettingsPhoneFiles,
    keywords: (l) => l.searchKwPhoneFiles,
    link: 'phone-files',
    condition: SpotCondition.localHost,
    androidOnly: true,
  );
  static final permissionPhoneConfirm = SettingSpot(
    'permission-phone-confirm',
    page: SettingsPageId.permission,
    title: (l) => l.hubPermissionPhoneConfirm,
    keywords: (l) => l.searchKwPhoneConfirmEntry,
    androidOnly: true,
  );

  static final visualReplies = SettingSpot(
    'visual-replies',
    page: SettingsPageId.personalization,
    title: (l) => l.hubSettingsVisualReplies,
    keywords: (l) => l.searchKwVisualReplies,
    condition: SpotCondition.localHost,
  );

  static final phoneA11yRestore = SettingSpot(
    'phone-a11y-restore',
    page: SettingsPageId.phone,
    title: (l) => l.a11yRestoreTitle,
    keywords: (l) => l.searchKwA11yRestore,
    condition: SpotCondition.phoneControlOn,
  );
  static final phoneConfirm = SettingSpot(
    'phone-confirm',
    page: SettingsPageId.phone,
    title: (l) => l.phoneConfirmTitle,
    keywords: (l) => l.searchKwPhoneConfirm,
    freq: Freq.medium,
    link: 'phone-confirm',
  );
  static final phoneAutoCollapse = SettingSpot(
    'phone-auto-collapse',
    page: SettingsPageId.phone,
    title: (l) => l.phoneAutoCollapse,
    keywords: (l) => l.searchKwPhoneAutoCollapse,
    condition: SpotCondition.phoneControlOn,
  );
  static final phoneEdgeGlow = SettingSpot(
    'phone-edge-glow',
    page: SettingsPageId.phone,
    title: (l) => l.phoneEdgeGlow,
    keywords: (l) => l.searchKwPhoneEdgeGlow,
    condition: SpotCondition.phoneControlOn,
  );
  static final phoneSystemIsland = SettingSpot(
    'phone-system-island',
    page: SettingsPageId.phone,
    title: (l) => l.phoneSystemIsland,
    keywords: (l) => l.searchKwPhoneSystemIsland,
    condition: SpotCondition.phoneControlOn,
  );
  static final phoneReturn = SettingSpot(
    'phone-return',
    page: SettingsPageId.phone,
    title: (l) => l.phoneReturnAfterDone,
    keywords: (l) => l.searchKwPhoneReturn,
    condition: SpotCondition.phoneControlOn,
    iosToo: true,
  );
  static final phoneBackgroundGuide = SettingSpot(
    'phone-background-guide',
    page: SettingsPageId.phone,
    title: (l) => l.phoneBackgroundGuideTitle,
    keywords: (l) => l.searchKwPhoneBackgroundGuide,
    condition: SpotCondition.phoneControlOn,
  );

  static final pluginsMarket = SettingSpot(
    'plugins-market',
    page: SettingsPageId.plugins,
    title: (l) => l.pluginsMarketTitle,
    keywords: (l) => l.searchKwPluginsMarket,
  );

  static final webSearchKey = SettingSpot(
    'web-search-key',
    page: SettingsPageId.webSearch,
    title: (l) => l.searchApiKey,
    keywords: (l) => l.searchKwWebSearchKey,
    field: const SpotField(['web-search-deepseek', 'web-deepseek-api'], 'apiKey'),
    condition: SpotCondition.engineField,
  );

  static final darkMode = SettingSpot(
    'dark-mode',
    page: SettingsPageId.appearance,
    title: (l) => l.hubThemeLightDark,
    keywords: (l) => l.searchKwDarkMode,
    freq: Freq.medium,
    link: 'dark-mode',
  );
  static final accent = SettingSpot(
    'accent',
    page: SettingsPageId.appearance,
    title: (l) => l.pluginsColors,
    keywords: (l) => l.searchKwAccent,
    ohosKeywords: (l) => l.harmonyKwAccent,
  );
  static final tileStyle = SettingSpot(
    'tile-style',
    page: SettingsPageId.appearance,
    title: (l) => l.pluginsFeatureIcons,
    keywords: (l) => l.searchKwTileStyle,
  );
  static final appIcon = SettingSpot(
    'app-icon',
    page: SettingsPageId.appearance,
    title: (l) => l.pluginsAppIcon,
    keywords: (l) => l.searchKwAppIcon,
  );
  static final iconShortcut = SettingSpot(
    'icon-shortcut',
    page: SettingsPageId.appearance,
    title: (l) => l.iconShortcutRow,
    keywords: (l) => l.searchKwIconShortcut,
    iosLacks: true,
  );
  static final launchScreen = SettingSpot(
    'launch-screen',
    page: SettingsPageId.appearance,
    title: (l) => l.launchScreenTitle,
    keywords: (l) => l.searchKwLaunchScreen,
  );
  static final wallpaper = SettingSpot(
    'wallpaper',
    page: SettingsPageId.appearance,
    title: (l) => l.wallpaperTitle,
    keywords: (l) => l.searchKwWallpaper,
  );

  static final petSize = SettingSpot(
    'pet-size',
    page: SettingsPageId.pets,
    title: (l) => l.botsPetSize,
    keywords: (l) => l.searchKwPetSize,
  );
  static final petQuiet = SettingSpot(
    'pet-quiet',
    page: SettingsPageId.pets,
    title: (l) => l.botsPetQuiet,
    keywords: (l) => l.searchKwPetQuiet,
  );
  static final petOutsideApp = SettingSpot(
    'pet-outside-app',
    page: SettingsPageId.pets,
    title: (l) => l.botsPetOutsideApp,
    keywords: (l) => l.searchKwPetOutside,
    androidOnly: true,
    iosToo: true,
  );
  static final petDisplayWhen = SettingSpot(
    'pet-display-when',
    page: SettingsPageId.pets,
    title: (l) => l.botsPetDisplayWhen,
    keywords: (l) => l.searchKwPetDisplayWhen,
    androidOnly: true,
    iosToo: true,
  );
  static final petOverlayFade = SettingSpot(
    'pet-overlay-fade',
    page: SettingsPageId.pets,
    title: (l) => l.botsPetFadeIdle,
    keywords: (l) => l.searchKwPetFade,
    androidOnly: true,
  );
  static final petMake = SettingSpot(
    'pet-make',
    page: SettingsPageId.pets,
    title: (l) => l.botsPetMake,
    keywords: (l) => l.searchKwPets,
  );
  static final workshop = SettingSpot(
    'workshop',
    page: SettingsPageId.pets,
    title: (l) => l.workshopTitle,
    keywords: (l) => l.searchKwWorkshop,
    condition: SpotCondition.workshopBuilt,
  );

  static final slimMode = SettingSpot(
    'slim-mode',
    page: SettingsPageId.interface,
    title: (l) => l.slimTitle,
    keywords: (l) => l.searchKwSlimMode,
    link: 'slim-mode',
  );
  static final uiMode = SettingSpot(
    'ui-mode',
    page: SettingsPageId.interface,
    title: (l) => l.hubInterfaceHome,
    keywords: (l) => l.searchKwUiMode,
  );
  static final hardwareEnterSends = SettingSpot(
    'hardware-enter-sends',
    page: SettingsPageId.interface,
    title: (l) => l.hubHardwareEnterSends,
    keywords: (l) => l.hubHardwareEnterSendsHint,
  );
  static final chatSuggestions = SettingSpot(
    'chat-suggestions',
    page: SettingsPageId.interface,
    title: (l) => l.hubChatSuggestions,
    keywords: (l) => l.searchKwChatSuggestions,
  );
  static final feelHaptics = SettingSpot(
    'feel-haptics',
    page: SettingsPageId.interface,
    title: (l) => l.feelHaptics,
    keywords: (l) => l.searchKwFeelHaptics,
  );
  static final feelStreamHaptics = SettingSpot(
    'feel-stream-haptics',
    page: SettingsPageId.interface,
    title: (l) => l.feelStreamHaptics,
    keywords: (l) => l.searchKwFeelHaptics,
  );
  static final feelSounds = SettingSpot(
    'feel-sounds',
    page: SettingsPageId.interface,
    title: (l) => l.feelSounds,
    keywords: (l) => l.searchKwFeelSounds,
    androidOnly: true,
    iosToo: true,
  );
  static final feelLaunchSound = SettingSpot(
    'feel-launch-sound',
    page: SettingsPageId.interface,
    title: (l) => l.feelLaunchSound,
    keywords: (l) => l.searchKwFeelLaunchSound,
    androidOnly: true,
    iosToo: true,
  );
  static final quickPanel = SettingSpot(
    'quick-panel',
    page: SettingsPageId.interface,
    title: (l) => l.hubQuickPanel,
    keywords: (l) => l.searchKwQuickPanel,
  );
  static final tableTint = SettingSpot(
    'table-tint',
    page: SettingsPageId.interface,
    title: (l) => l.hubTableTint,
    keywords: (l) => l.searchKwTableTint,
  );
  static final webApp = SettingSpot(
    'web-app',
    page: SettingsPageId.interface,
    title: (l) => l.commonWeb,
    keywords: (l) => l.searchKwGeneral,
    link: 'general',
  );
  static final openWeb = SettingSpot(
    'open-web',
    page: SettingsPageId.interface,
    title: (l) => l.hubInterfaceOpenWeb,
    keywords: (l) => l.searchKwOpenWeb,
  );
  static final webPhoneLayout = SettingSpot(
    'web-phone-layout',
    page: SettingsPageId.interface,
    title: (l) => l.hubInterfacePhoneLayout,
    keywords: (l) => l.searchKwWebPhoneLayout,
  );
  static final webCodingView = SettingSpot(
    'web-coding-view',
    page: SettingsPageId.interface,
    title: (l) => l.engineGeneralShowCodingView,
    keywords: (l) => l.searchKwWebCodingView,
    field: const SpotField(['ui-settings'], 'enabled'),
    condition: SpotCondition.engineField,
  );
  static final webCollapse = SettingSpot(
    'web-collapse',
    page: SettingsPageId.interface,
    title: (l) => l.engineGeneralCollapseTiming,
    keywords: (l) => l.searchKwWebCollapse,
    field: const SpotField(['ui-chat'], 'collapseTiming'),
    condition: SpotCondition.engineField,
  );
  static final webBusySend = SettingSpot(
    'web-busy-send',
    page: SettingsPageId.interface,
    title: (l) => l.engineGeneralBusySend,
    keywords: (l) => l.searchKwWebBusySend,
    field: const SpotField(['ui-conversation'], 'busyEnter'),
    condition: SpotCondition.engineField,
  );

  static final refreshRate = SettingSpot(
    'refresh-rate',
    page: SettingsPageId.performance,
    title: (l) => l.performanceRefresh,
    keywords: (l) => l.searchKwRefreshRate,
    iosLacks: true,
  );
  static final blur = SettingSpot(
    'blur',
    page: SettingsPageId.performance,
    title: (l) => l.performanceBlur,
    keywords: (l) => l.searchKwBlur,
  );
  static final animations = SettingSpot(
    'animations',
    page: SettingsPageId.performance,
    title: (l) => l.performanceAnimations,
    keywords: (l) => l.searchKwAnimations,
  );
  static final fluidMotion = SettingSpot(
    'fluid-motion',
    page: SettingsPageId.performance,
    title: (l) => l.performanceFluid,
    keywords: (l) => l.searchKwFluidMotion,
    condition: SpotCondition.animationsOn,
  );
  static final progressiveBlur = SettingSpot(
    'progressive-blur',
    page: SettingsPageId.performance,
    title: (l) => l.performanceProgressiveBlur,
    keywords: (l) => l.searchKwMotionDetails,
    condition: SpotCondition.animationsOn,
  );
  static final textShimmer = SettingSpot(
    'text-shimmer',
    page: SettingsPageId.performance,
    title: (l) => l.performanceTextShimmer,
    keywords: (l) => l.searchKwMotionDetails,
    condition: SpotCondition.animationsOn,
  );
  static final textScramble = SettingSpot(
    'text-scramble',
    page: SettingsPageId.performance,
    title: (l) => l.performanceTextScramble,
    keywords: (l) => l.searchKwMotionDetails,
    condition: SpotCondition.animationsOn,
  );
  static final dynamicToolbar = SettingSpot(
    'dynamic-toolbar',
    page: SettingsPageId.performance,
    title: (l) => l.performanceDynamicToolbar,
    keywords: (l) => l.searchKwMotionDetails,
    condition: SpotCondition.animationsOn,
  );

  static final notifyEnabled = SettingSpot(
    'notify-enabled',
    page: SettingsPageId.notifications,
    title: (l) => l.pluginsAllowNotifications,
    keywords: (l) => l.searchKwNotifyEnabled,
  );
  static final notifyDone = SettingSpot(
    'notify-done',
    page: SettingsPageId.notifications,
    title: (l) => l.pluginsTurnComplete,
    keywords: (l) => l.searchKwNotifyDone,
  );
  static final notifyFailed = SettingSpot(
    'notify-failed',
    page: SettingsPageId.notifications,
    title: (l) => l.pluginsErrorOrStopped,
    keywords: (l) => l.searchKwNotifyFailed,
  );
  static final notifyApproval = SettingSpot(
    'notify-approval',
    page: SettingsPageId.notifications,
    title: (l) => l.commonWaitingApproval,
    keywords: (l) => l.searchKwNotifyApproval,
  );
  static final notifyQuestion = SettingSpot(
    'notify-question',
    page: SettingsPageId.notifications,
    title: (l) => l.pluginsQuestions,
    keywords: (l) => l.searchKwNotifyQuestion,
  );
  static final notifyLive = SettingSpot(
    'notify-live',
    page: SettingsPageId.notifications,
    title: (l) => l.liveSettingsSwitch,
    ohosTitle: (l) => l.harmonyLiveSwitch,
    keywords: (l) => l.searchKwNotifyLive,
    ohosKeywords: (l) => l.harmonyKwNotifyLive,
  );
  static final notifySystem = SettingSpot(
    'notify-system',
    page: SettingsPageId.notifications,
    title: (l) => l.pluginsSoundBannerLockScreen,
    keywords: (l) => l.searchKwNotifySystem,
  );

  static final shareConfig = SettingSpot(
    'share-config',
    page: SettingsPageId.privacy,
    title: (l) => l.hubSettingsShareConfig,
    keywords: (l) => l.searchKwShareConfig,
  );
  static final usageStats = SettingSpot(
    'usage-stats',
    page: SettingsPageId.privacy,
    title: (l) => l.usageStatsTitle,
    keywords: (l) => l.searchKwUsageStats,
    link: 'usage-stats',
  );
  static final chatLogUpload = SettingSpot(
    'chat-log-upload',
    page: SettingsPageId.privacy,
    title: (l) => l.engineChatLogUpload,
    keywords: (l) => l.searchKwChatLogUpload,
    field: const SpotField(['session-log-deepseek'], 'enabled'),
    condition: SpotCondition.engineField,
  );

  static final autoStart = SettingSpot(
    'auto-start',
    page: SettingsPageId.engine,
    title: (l) => l.phoneEngineAutoStart,
    keywords: (l) => l.searchKwAutoStart,
  );
  static final autoSafe = SettingSpot(
    'auto-safe',
    page: SettingsPageId.engine,
    title: (l) => l.phoneSafeAutoSettings,
    keywords: (l) => l.searchKwAutoSafe,
    androidOnly: true,
  );
  static final safeMode = SettingSpot(
    'safe-mode',
    page: SettingsPageId.engine,
    title: (l) => l.phoneSafeStartSettings,
    altTitle: (l) => l.phoneSafeLeave,
    keywords: (l) => l.searchKwSafeMode,
    iosLacks: true,
  );
  static final workspaceRecovery = SettingSpot(
    'workspace-recovery',
    page: SettingsPageId.engine,
    title: (l) => l.workspaceRecoveryEnable,
    altTitle: (l) => l.workspaceRecoveryDisable,
    keywords: (l) => l.searchKwWorkspaceRecovery,
  );
  static final workspaceShare = SettingSpot(
    'saf-workspace-share',
    page: SettingsPageId.engine,
    title: (l) => l.fileSharingWorkspaceTitle,
    keywords: (l) => l.searchKwWorkspaceShare,
    androidOnly: true,
  );
  static final rootMaintenance = SettingSpot(
    'saf-root-maintenance',
    page: SettingsPageId.engine,
    title: (l) => l.fileSharingRootMaintenanceTitle,
    keywords: (l) => l.searchKwRootMaintenance,
    androidOnly: true,
  );
  static final openDocumentsUi = SettingSpot(
    'saf-open-documents-ui',
    page: SettingsPageId.engine,
    title: (l) => l.fileSharingOpenFilesTitle,
    keywords: (l) => l.searchKwOpenDocumentsUi,
    androidOnly: true,
  );
  static final engineReset = SettingSpot(
    'engine-reset',
    page: SettingsPageId.engine,
    title: (l) => l.phoneEngineReset,
    keywords: (l) => l.searchKwEngineReset,
  );
  static final engineUninstall = SettingSpot(
    'engine-uninstall',
    page: SettingsPageId.engine,
    title: (l) => l.localEnvUninstall,
    keywords: (l) => l.searchKwEngineUninstall,
    ohosKeywords: (l) => l.harmonyKwEngineUninstall,
  );

  static final pairComputer = SettingSpot(
    'pair-computer',
    page: SettingsPageId.remote,
    title: (l) => l.computerPairEntry,
    keywords: (l) => l.searchKwPairComputer,
  );
  static final addSshHost = SettingSpot(
    'add-ssh-host',
    page: SettingsPageId.remote,
    title: (l) => l.remoteAddSshHost,
    keywords: (l) => l.searchKwAddSshHost,
  );
  static final remoteAutoConnect = SettingSpot(
    'remote-auto-connect',
    page: SettingsPageId.remote,
    title: (l) => l.remoteAutoConnectOnStartup,
    keywords: (l) => l.searchKwRemoteAutoConnect,
  );

  static final remoteSessionBackup = SettingSpot(
    'remote-session-backup',
    page: SettingsPageId.remote,
    title: (l) => l.backupTitle,
    keywords: (l) => l.backupSearchKeywords,
  );

  static final remoteCompactHistory = SettingSpot(
    'remote-compact-history',
    page: SettingsPageId.remote,
    title: (l) => l.remoteCompactHistory,
    keywords: (l) => l.searchKwRemoteCompactHistory,
  );

  static final subagentDepth = SettingSpot(
    'subagent-depth',
    page: SettingsPageId.subagent,
    title: (l) => l.engineSubagentMaxDepth,
    keywords: (l) => l.searchKwSubagentDepth,
    field: const SpotField(['subagent'], 'maxDepth'),
    condition: SpotCondition.engineField,
  );
  static final parallelCalls = SettingSpot(
    'parallel-calls',
    page: SettingsPageId.agentLoop,
    title: (l) => l.engineAgentMaxParallelCalls,
    keywords: (l) => l.searchKwParallelCalls,
    field: const SpotField(['agent-loop'], 'maxParallelToolCalls'),
    condition: SpotCondition.engineField,
  );
  static final commandTimeout = SettingSpot(
    'command-timeout',
    page: SettingsPageId.shell,
    title: (l) => l.engineFieldCommandTimeout,
    keywords: (l) => l.searchKwCommandTimeout,
    field: const SpotField(['bash-sandbox', 'pwsh-sandbox'], 'timeoutMs'),
    condition: SpotCondition.engineField,
  );

  static final version = SettingSpot(
    'version',
    page: SettingsPageId.about,
    title: (l) => l.commonVersion,
    keywords: (l) => l.searchKwVersion,
  );
  static final updateCheck = SettingSpot(
    'update-check',
    page: SettingsPageId.about,
    title: (l) => l.updateCheck,
    keywords: (l) => l.searchKwUpdate,
  );
  static final updateAuto = SettingSpot(
    'update-auto',
    page: SettingsPageId.about,
    title: (l) => l.updateAutoCheck,
    keywords: (l) => l.searchKwUpdateAuto,
  );
  static final star = SettingSpot(
    'star',
    page: SettingsPageId.about,
    title: (l) => l.starSettingsTitle,
    keywords: (l) => l.searchKwStar,
  );
  static final licenses = SettingSpot(
    'licenses',
    page: SettingsPageId.about,
    title: (l) => l.hubSettingsLicenses,
    keywords: (l) => l.searchKwLicenses,
  );
}

final _rows = <SettingSpot>[
  Spots.chatTextSize,
  if (isDesktop) Spots.desktopScale,
  if (isDesktop) Spots.wheelSpeed,
  Spots.foldTurns,
  Spots.language,
  Spots.askAi,
  Spots.community,
  Spots.agents,
  Spots.addProvider,
  Spots.permissionCurrent,
  Spots.permissionDefault,
  Spots.phoneFiles,
  Spots.permissionPhoneConfirm,
  Spots.visualReplies,
  Spots.phoneA11yRestore,
  Spots.phoneConfirm,
  Spots.phoneAutoCollapse,
  Spots.phoneEdgeGlow,
  Spots.phoneSystemIsland,
  Spots.phoneReturn,
  Spots.phoneBackgroundGuide,
  Spots.pluginsMarket,
  Spots.webSearchKey,
  Spots.darkMode,
  Spots.accent,
  Spots.tileStyle,
  Spots.appIcon,
  Spots.iconShortcut,
  Spots.launchScreen,
  Spots.wallpaper,
  Spots.petSize,
  Spots.petQuiet,
  Spots.petOutsideApp,
  Spots.petDisplayWhen,
  Spots.petOverlayFade,
  Spots.petMake,
  Spots.workshop,
  Spots.slimMode,
  Spots.uiMode,
  Spots.hardwareEnterSends,
  Spots.chatSuggestions,
  Spots.feelHaptics,
  Spots.feelStreamHaptics,
  Spots.feelSounds,
  Spots.feelLaunchSound,
  Spots.quickPanel,
  Spots.tableTint,
  Spots.webApp,
  Spots.openWeb,
  Spots.webPhoneLayout,
  Spots.webCodingView,
  Spots.webCollapse,
  Spots.webBusySend,
  Spots.refreshRate,
  Spots.blur,
  Spots.animations,
  Spots.fluidMotion,
  Spots.progressiveBlur,
  Spots.textShimmer,
  Spots.textScramble,
  Spots.dynamicToolbar,
  Spots.notifyEnabled,
  Spots.notifyDone,
  Spots.notifyFailed,
  Spots.notifyApproval,
  Spots.notifyQuestion,
  Spots.notifyLive,
  Spots.notifySystem,
  Spots.shareConfig,
  Spots.usageStats,
  Spots.chatLogUpload,
  Spots.autoStart,
  Spots.autoSafe,
  Spots.safeMode,
  Spots.workspaceRecovery,
  Spots.workspaceShare,
  Spots.rootMaintenance,
  Spots.openDocumentsUi,
  Spots.engineReset,
  Spots.engineUninstall,
  Spots.pairComputer,
  Spots.addSshHost,
  Spots.remoteAutoConnect,
  Spots.remoteCompactHistory,
  Spots.remoteSessionBackup,
  Spots.subagentDepth,
  Spots.parallelCalls,
  Spots.commandTimeout,
  Spots.version,
  Spots.updateCheck,
  Spots.updateAuto,
  Spots.star,
  Spots.licenses,
];
