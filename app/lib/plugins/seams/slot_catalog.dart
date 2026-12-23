import 'package:flutter/foundation.dart';

const slotCatalogRelease = '0.3.0-rc.2';

enum SlotKind { single, list, keyed, chain, hoc }

enum SlotScope { root, session, sessionMaybe }

enum IslandForm { page, panel, overlay, probe }

enum SeatPriority {
  p0,
  p1,
  p2,

  message,

  other,

  never,
}

enum SlotInference {
  none,

  bundleConfig,

  rowConfig,
}

@immutable
class SeatPolicy {
  const SeatPolicy({
    required this.priority,
    this.islands = const {},
    this.needsOccupancy = false,
    this.masks = true,
    this.optIn = false,
    this.webLink = true,
    this.inference = SlotInference.none,
  });

  final SeatPriority priority;

  final Set<IslandForm> islands;

  final bool needsOccupancy;

  final bool masks;

  bool get masksOfficial => needsOccupancy && masks;

  final bool optIn;

  final bool webLink;
  final SlotInference inference;

  bool get seatable => priority != SeatPriority.never;

  static const p0Page = SeatPolicy(priority: SeatPriority.p0, islands: {IslandForm.page});
  static const p0BundleConfig = SeatPolicy(
    priority: SeatPriority.p0,
    islands: {IslandForm.page},
    inference: SlotInference.bundleConfig,
  );
  static const p0RowConfig = SeatPolicy(
    priority: SeatPriority.p0,
    islands: {IslandForm.page},
    inference: SlotInference.rowConfig,
  );

  static const p0Entry = SeatPolicy(priority: SeatPriority.p0);
  static const p1Panel = SeatPolicy(priority: SeatPriority.p1, islands: {IslandForm.panel}, needsOccupancy: true);
  static const p1MaskedPage = SeatPolicy(priority: SeatPriority.p1, islands: {IslandForm.page}, needsOccupancy: true);

  static const p1ViewPage = SeatPolicy(
    priority: SeatPriority.p1,
    islands: {IslandForm.page},
    needsOccupancy: true,
    masks: false,
  );
  static const p2Overlay = SeatPolicy(
    priority: SeatPriority.p2,
    islands: {IslandForm.overlay},
    needsOccupancy: true,
    optIn: true,
  );

  static const p2Native = SeatPolicy(priority: SeatPriority.p2, webLink: false);
  static const message = SeatPolicy(priority: SeatPriority.message);
  static const other = SeatPolicy(priority: SeatPriority.other);
  static const never = SeatPolicy(priority: SeatPriority.never, webLink: false);
}

@immutable
class SlotInfo {
  const SlotInfo(
    this.key,
    this.kind,
    this.scope, {
    this.replacesShippedUi = false,
    this.wrapsOwnerContent = false,
    this.policy = SeatPolicy.other,
    this.synthetic = false,
  });

  final String key;
  final SlotKind kind;
  final SlotScope scope;

  final bool replacesShippedUi;

  final bool wrapsOwnerContent;
  final SeatPolicy policy;

  final bool synthetic;

  bool get seatable => policy.seatable;

  bool get needsSession => scope == SlotScope.session;
}

abstract final class Slots {
  static const settingsSection = 'settings.section';
  static const bundleConfig = 'plugins.bundle.config';
  static const rowConfig = 'plugins.row.config';
  static const rightPaneTab = 'sidebar.right.pane.tab';
  static const rightPaneTabTitle = 'sidebar.right.pane.tab.title';
  static const main = 'main';
  static const panelList = 'sidebar.panellist';
  static const cordisView = 'tool.view.cordis';
  static const inputDock = 'conversation.input.dock';
  static const inputLeft = 'conversation.input.left';
  static const inputRight = 'conversation.input.right';
  static const inputOverlay = 'conversation.input.overlay';
  static const composerDock = 'conversation.composer.dock';
  static const headerActions = 'conversation.session.header.actions';
  static const headerUtilities = 'conversation.session.header.utilities';

  static const conversationView = 'conversation.view';

  static const headerViewsActions = 'conversation.session.header.views.actions';
  static const panelListActions = 'sidebar.panellist.actions';
  static const guideActions = 'sidebar.right.tab.guide.actions';
  static const generalItem = 'settings.general.item';
  static const shellOverlay = 'shell.overlay';
  static const sidebarFooter = 'sidebar.footer.action';
  static const settingsPluginsTab = 'settings.plugins.tab';
  static const pluginDetailSection = 'plugins.detail.section';

  static const dshGoPanel = 'pua.panel';

  static const seated = {
    settingsSection,
    generalItem,
    bundleConfig,
    rowConfig,
    main,
    panelList,
    rightPaneTab,
    rightPaneTabTitle,
    cordisView,
    dshGoPanel,
    conversationView,
    sidebarFooter,
    settingsPluginsTab,
    pluginDetailSection,
    ...chatPanel,
  };

  static const chatSheet = 'pua.chat';

  static const chatPanel = [
    inputDock,
    inputLeft,
    inputRight,
    inputOverlay,
    composerDock,
    headerActions,
    headerUtilities,
  ];
}

SlotInfo? slotInfo(String key) => slotCatalog[key] ?? _legacySlotCatalog[key];

SeatPolicy seatPolicyOf(String key) => slotInfo(key)?.policy ?? SeatPolicy.other;

const Map<String, SlotInfo> _legacySlotCatalog = {
  'settings.plugins.tab': SlotInfo(
    'settings.plugins.tab',
    SlotKind.list,
    SlotScope.root,
    policy: SeatPolicy.p1MaskedPage,
  ),
};

const Map<String, SlotInfo> slotCatalog = {
  'connectors.actions': SlotInfo('connectors.actions', SlotKind.list, SlotScope.root),
  'connectors.custom': SlotInfo('connectors.custom', SlotKind.single, SlotScope.root, replacesShippedUi: true),
  'contextMenu.content': SlotInfo('contextMenu.content', SlotKind.keyed, SlotScope.root, replacesShippedUi: true),
  'contextMenu.icon': SlotInfo('contextMenu.icon', SlotKind.keyed, SlotScope.root, replacesShippedUi: true),
  'conversation.approval.detail': SlotInfo(
    'conversation.approval.detail',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.chat.aside': SlotInfo(
    'conversation.chat.aside',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.chat.assistant-actions': SlotInfo(
    'conversation.chat.assistant-actions',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.message,
  ),
  'conversation.chat.commandview': SlotInfo(
    'conversation.chat.commandview',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.chat.flow': SlotInfo(
    'conversation.chat.flow',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.chat.markdown.fence': SlotInfo(
    'conversation.chat.markdown.fence',
    SlotKind.hoc,
    SlotScope.session,
    wrapsOwnerContent: true,
  ),
  'conversation.chat.message.images': SlotInfo(
    'conversation.chat.message.images',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.chat.node': SlotInfo(
    'conversation.chat.node',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.message,
  ),
  'conversation.chat.reasoning.body': SlotInfo(
    'conversation.chat.reasoning.body',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.chat.selection-actions': SlotInfo(
    'conversation.chat.selection-actions',
    SlotKind.list,
    SlotScope.session,
  ),
  'conversation.chat.text-interaction': SlotInfo(
    'conversation.chat.text-interaction',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.chat.turnTail': SlotInfo(
    'conversation.chat.turnTail',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.message,
  ),
  'conversation.chat.user-actions': SlotInfo('conversation.chat.user-actions', SlotKind.list, SlotScope.session),
  'conversation.chat.user.before': SlotInfo('conversation.chat.user.before', SlotKind.chain, SlotScope.session),
  'conversation.chat.user.images': SlotInfo(
    'conversation.chat.user.images',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.composer': SlotInfo('conversation.composer', SlotKind.chain, SlotScope.session),
  'conversation.composer.bar': SlotInfo(
    'conversation.composer.bar',
    SlotKind.single,
    SlotScope.sessionMaybe,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.composer.dock': SlotInfo(
    'conversation.composer.dock',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.header': SlotInfo(
    'conversation.header',
    SlotKind.single,
    SlotScope.sessionMaybe,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.header.leading': SlotInfo('conversation.header.leading', SlotKind.single, SlotScope.root),
  'conversation.hero.agentPreset': SlotInfo(
    'conversation.hero.agentPreset',
    SlotKind.single,
    SlotScope.sessionMaybe,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.hero.brand.mark': SlotInfo('conversation.hero.brand.mark', SlotKind.single, SlotScope.root),
  'conversation.hero.frame': SlotInfo('conversation.hero.frame', SlotKind.hoc, SlotScope.root, wrapsOwnerContent: true),
  'conversation.hero.options': SlotInfo('conversation.hero.options', SlotKind.list, SlotScope.session),
  'conversation.hero.workspace': SlotInfo(
    'conversation.hero.workspace',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.hero.workspace.directoryFlow': SlotInfo(
    'conversation.hero.workspace.directoryFlow',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.input.activity': SlotInfo(
    'conversation.input.activity',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.input.attachments': SlotInfo(
    'conversation.input.attachments',
    SlotKind.single,
    SlotScope.sessionMaybe,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.input.dock': SlotInfo(
    'conversation.input.dock',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.input.left': SlotInfo(
    'conversation.input.left',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.input.model': SlotInfo(
    'conversation.input.model',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.input.model.label': SlotInfo(
    'conversation.input.model.label',
    SlotKind.single,
    SlotScope.session,
    policy: SeatPolicy.never,
  ),
  'conversation.input.model.options': SlotInfo('conversation.input.model.options', SlotKind.list, SlotScope.session),
  'conversation.input.model.pane': SlotInfo(
    'conversation.input.model.pane',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.input.overlay': SlotInfo(
    'conversation.input.overlay',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.input.permission': SlotInfo(
    'conversation.input.permission',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.input.placeholder': SlotInfo('conversation.input.placeholder', SlotKind.chain, SlotScope.session),
  'conversation.input.plan': SlotInfo(
    'conversation.input.plan',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.input.right': SlotInfo(
    'conversation.input.right',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.plan-review.actions': SlotInfo('conversation.plan-review.actions', SlotKind.list, SlotScope.session),
  'conversation.session': SlotInfo(
    'conversation.session',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.session.header': SlotInfo(
    'conversation.session.header',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.session.header.actions': SlotInfo(
    'conversation.session.header.actions',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.session.header.corner': SlotInfo(
    'conversation.session.header.corner',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.session.header.lineage': SlotInfo(
    'conversation.session.header.lineage',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.session.header.utilities': SlotInfo(
    'conversation.session.header.utilities',
    SlotKind.list,
    SlotScope.session,
    policy: SeatPolicy.p1Panel,
  ),
  'conversation.session.header.views.actions': SlotInfo(
    'conversation.session.header.views.actions',
    SlotKind.list,
    SlotScope.root,
  ),
  'conversation.session.panel.activity.icon': SlotInfo(
    'conversation.session.panel.activity.icon',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.session.panel.activity.item.actions': SlotInfo(
    'conversation.session.panel.activity.item.actions',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.session.panel.activity.item.content': SlotInfo(
    'conversation.session.panel.activity.item.content',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.session.panel.activity.item.details': SlotInfo(
    'conversation.session.panel.activity.item.details',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.session.panel.activity.item.status': SlotInfo(
    'conversation.session.panel.activity.item.status',
    SlotKind.keyed,
    SlotScope.session,
  ),
  'conversation.session.panel.environment.row': SlotInfo(
    'conversation.session.panel.environment.row',
    SlotKind.list,
    SlotScope.session,
  ),
  'conversation.session.panel.section': SlotInfo(
    'conversation.session.panel.section',
    SlotKind.list,
    SlotScope.session,
  ),
  'conversation.session.panel.section.actions': SlotInfo(
    'conversation.session.panel.section.actions',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'conversation.trajectory.images': SlotInfo(
    'conversation.trajectory.images',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'conversation.user.text.node': SlotInfo(
    'conversation.user.text.node',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.message,
  ),
  'conversation.view': SlotInfo('conversation.view', SlotKind.list, SlotScope.session, policy: SeatPolicy.p1ViewPage),
  'deliverables.file.actions': SlotInfo('deliverables.file.actions', SlotKind.list, SlotScope.session),
  'deliverables.review.file.actions': SlotInfo('deliverables.review.file.actions', SlotKind.list, SlotScope.session),
  'devtools.bottom.tab': SlotInfo('devtools.bottom.tab', SlotKind.list, SlotScope.root),
  'forge.change-request.card.actions': SlotInfo('forge.change-request.card.actions', SlotKind.list, SlotScope.session),
  'forge.changes.file.menu': SlotInfo('forge.changes.file.menu', SlotKind.list, SlotScope.session),
  'forge.changes.toolbar': SlotInfo('forge.changes.toolbar', SlotKind.list, SlotScope.session),
  'forge.diff.comment.actions': SlotInfo('forge.diff.comment.actions', SlotKind.list, SlotScope.session),
  'forge.diff.line.annotation': SlotInfo('forge.diff.line.annotation', SlotKind.keyed, SlotScope.session),
  'forge.review.conversation': SlotInfo(
    'forge.review.conversation',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'main': SlotInfo('main', SlotKind.keyed, SlotScope.root, replacesShippedUi: true, policy: SeatPolicy.p0Page),
  'main.conversation': SlotInfo(
    'main.conversation',
    SlotKind.single,
    SlotScope.sessionMaybe,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'plugins.add.actions': SlotInfo('plugins.add.actions', SlotKind.list, SlotScope.root),
  'plugins.bundle.activation': SlotInfo(
    'plugins.bundle.activation',
    SlotKind.keyed,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'plugins.bundle.config': SlotInfo(
    'plugins.bundle.config',
    SlotKind.keyed,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.p0BundleConfig,
  ),
  'plugins.detail.actions': SlotInfo('plugins.detail.actions', SlotKind.list, SlotScope.root),
  'plugins.detail.badge': SlotInfo('plugins.detail.badge', SlotKind.list, SlotScope.root),
  'plugins.detail.section': SlotInfo(
    'plugins.detail.section',
    SlotKind.list,
    SlotScope.root,
    policy: SeatPolicy.p1MaskedPage,
  ),
  'plugins.item': SlotInfo('plugins.item', SlotKind.list, SlotScope.root),
  'plugins.item.control': SlotInfo(
    'plugins.item.control',
    SlotKind.keyed,
    SlotScope.root,
    replacesShippedUi: true,
  ),
  'plugins.row.config': SlotInfo(
    'plugins.row.config',
    SlotKind.keyed,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.p0RowConfig,
  ),
  'plugins.tab': SlotInfo('plugins.tab', SlotKind.list, SlotScope.root),
  'rightbar': SlotInfo('rightbar', SlotKind.single, SlotScope.root, replacesShippedUi: true, policy: SeatPolicy.never),
  'rightbar.session': SlotInfo(
    'rightbar.session',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'root': SlotInfo('root', SlotKind.single, SlotScope.root, replacesShippedUi: true, policy: SeatPolicy.never),
  'settings.action': SlotInfo('settings.action', SlotKind.list, SlotScope.root),
  'settings.close': SlotInfo(
    'settings.close',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'settings.general.group': SlotInfo('settings.general.group', SlotKind.list, SlotScope.root),
  'settings.general.group.data.item': SlotInfo('settings.general.group.data.item', SlotKind.list, SlotScope.root),
  'settings.general.group.display.item': SlotInfo('settings.general.group.display.item', SlotKind.list, SlotScope.root),
  'settings.general.group.interaction.item': SlotInfo(
    'settings.general.group.interaction.item',
    SlotKind.list,
    SlotScope.root,
  ),
  'settings.general.group.notifications.item': SlotInfo(
    'settings.general.group.notifications.item',
    SlotKind.list,
    SlotScope.root,
  ),
  'settings.general.group.updates.item': SlotInfo('settings.general.group.updates.item', SlotKind.list, SlotScope.root),
  'settings.general.item': SlotInfo(
    'settings.general.item',
    SlotKind.list,
    SlotScope.root,
    policy: SeatPolicy.p1MaskedPage,
  ),
  'settings.header': SlotInfo(
    'settings.header',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'settings.launcher': SlotInfo(
    'settings.launcher',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'settings.launcher.notifications': SlotInfo(
    'settings.launcher.notifications',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
  ),
  'settings.models.footer': SlotInfo('settings.models.footer', SlotKind.list, SlotScope.root),
  'settings.models.provider-card': SlotInfo('settings.models.provider-card', SlotKind.keyed, SlotScope.root),
  'settings.models.sign-in': SlotInfo(
    'settings.models.sign-in',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'settings.notice': SlotInfo('settings.notice', SlotKind.single, SlotScope.root, replacesShippedUi: true),
  'settings.onboarding': SlotInfo('settings.onboarding', SlotKind.list, SlotScope.root),
  'settings.remoteConnection.content': SlotInfo(
    'settings.remoteConnection.content',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
  ),
  'settings.remoteConnection.extensions': SlotInfo(
    'settings.remoteConnection.extensions',
    SlotKind.list,
    SlotScope.root,
  ),
  'settings.section': SlotInfo('settings.section', SlotKind.list, SlotScope.root, policy: SeatPolicy.p0Page),
  'settings.section.icon': SlotInfo('settings.section.icon', SlotKind.list, SlotScope.root),
  'settings.trigger': SlotInfo(
    'settings.trigger',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'shell.bottom': SlotInfo(
    'shell.bottom',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'shell.leading': SlotInfo(
    'shell.leading',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'shell.overlay': SlotInfo('shell.overlay', SlotKind.list, SlotScope.root, policy: SeatPolicy.p2Overlay),
  'shell.quota-notice': SlotInfo('shell.quota-notice', SlotKind.chain, SlotScope.root),
  'sidebar': SlotInfo('sidebar', SlotKind.single, SlotScope.root, replacesShippedUi: true, policy: SeatPolicy.never),
  'sidebar.brand.mark': SlotInfo(
    'sidebar.brand.mark',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.brand.name': SlotInfo(
    'sidebar.brand.name',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.chat.conversation': SlotInfo(
    'sidebar.chat.conversation',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.footer.action': SlotInfo(
    'sidebar.footer.action',
    SlotKind.list,
    SlotScope.root,
    policy: SeatPolicy.p1MaskedPage,
  ),
  'sidebar.panellist': SlotInfo('sidebar.panellist', SlotKind.list, SlotScope.root, policy: SeatPolicy.p0Entry),
  'sidebar.panellist.actions': SlotInfo('sidebar.panellist.actions', SlotKind.list, SlotScope.root),
  'sidebar.panellist.trailing': SlotInfo('sidebar.panellist.trailing', SlotKind.list, SlotScope.root),
  'sidebar.right.pane.tab': SlotInfo(
    'sidebar.right.pane.tab',
    SlotKind.keyed,
    SlotScope.session,
    policy: SeatPolicy.p0Page,
  ),
  'sidebar.right.pane.tab.title': SlotInfo(
    'sidebar.right.pane.tab.title',
    SlotKind.keyed,
    SlotScope.session,
    policy: SeatPolicy.never,
  ),
  'sidebar.right.tab.document': SlotInfo('sidebar.right.tab.document', SlotKind.keyed, SlotScope.session),
  'sidebar.right.tab.document.action': SlotInfo('sidebar.right.tab.document.action', SlotKind.keyed, SlotScope.session),
  'sidebar.right.tab.document.actions': SlotInfo(
    'sidebar.right.tab.document.actions',
    SlotKind.list,
    SlotScope.session,
  ),
  'sidebar.right.tab.document.office.native': SlotInfo(
    'sidebar.right.tab.document.office.native',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'sidebar.right.tab.document.office.native.action': SlotInfo(
    'sidebar.right.tab.document.office.native.action',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'sidebar.right.tab.document.office.pdf': SlotInfo(
    'sidebar.right.tab.document.office.pdf',
    SlotKind.keyed,
    SlotScope.session,
  ),
  'sidebar.right.tab.document.office.spreadsheet': SlotInfo(
    'sidebar.right.tab.document.office.spreadsheet',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'sidebar.right.tab.document.unpreviewable': SlotInfo(
    'sidebar.right.tab.document.unpreviewable',
    SlotKind.list,
    SlotScope.session,
  ),
  'sidebar.right.tab.files.actions': SlotInfo('sidebar.right.tab.files.actions', SlotKind.list, SlotScope.session),
  'sidebar.right.tab.guide': SlotInfo('sidebar.right.tab.guide', SlotKind.chain, SlotScope.session),
  'sidebar.right.tab.guide.actions': SlotInfo('sidebar.right.tab.guide.actions', SlotKind.list, SlotScope.root),
  'sidebar.right.tab.guide.entry': SlotInfo('sidebar.right.tab.guide.entry', SlotKind.keyed, SlotScope.session),
  'sidebar.right.tab.menu.item': SlotInfo('sidebar.right.tab.menu.item', SlotKind.list, SlotScope.session),
  'sidebar.session.action': SlotInfo('sidebar.session.action', SlotKind.hoc, SlotScope.root, wrapsOwnerContent: true),
  'sidebar.session.row.hover': SlotInfo('sidebar.session.row.hover', SlotKind.list, SlotScope.root),
  'sidebar.session.row.leading': SlotInfo('sidebar.session.row.leading', SlotKind.list, SlotScope.root),
  'sidebar.session.row.trailing': SlotInfo('sidebar.session.row.trailing', SlotKind.list, SlotScope.root),
  'sidebar.settings': SlotInfo(
    'sidebar.settings',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.toggle.badge': SlotInfo(
    'sidebar.toggle.badge',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.workspaces': SlotInfo(
    'sidebar.workspaces',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.workspaces.directoryFlow': SlotInfo(
    'sidebar.workspaces.directoryFlow',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'sidebar.workspaces.session.menu.item': SlotInfo(
    'sidebar.workspaces.session.menu.item',
    SlotKind.list,
    SlotScope.root,
  ),
  'sidebar.workspaces.session.row.action': SlotInfo(
    'sidebar.workspaces.session.row.action',
    SlotKind.list,
    SlotScope.root,
  ),
  'sidechat.conversation': SlotInfo(
    'sidechat.conversation',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
  ),
  'tool.call.images': SlotInfo(
    'tool.call.images',
    SlotKind.single,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.message,
  ),
  'tool.call.toolview': SlotInfo(
    'tool.call.toolview',
    SlotKind.keyed,
    SlotScope.session,
    replacesShippedUi: true,
    policy: SeatPolicy.message,
  ),
  'tool.view.cordis': SlotInfo('tool.view.cordis', SlotKind.keyed, SlotScope.session, policy: SeatPolicy.p0Page),
  'workspace.picker.directoryFlow': SlotInfo(
    'workspace.picker.directoryFlow',
    SlotKind.single,
    SlotScope.root,
    replacesShippedUi: true,
  ),
  'workspace.toast': SlotInfo(
    'workspace.toast',
    SlotKind.keyed,
    SlotScope.root,
    replacesShippedUi: true,
    policy: SeatPolicy.never,
  ),
  'pua.panel': SlotInfo(
    'pua.panel',
    SlotKind.keyed,
    SlotScope.sessionMaybe,
    policy: SeatPolicy.p2Native,
    synthetic: true,
  ),
};
