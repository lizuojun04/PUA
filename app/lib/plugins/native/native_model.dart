import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals, setEquals;
import 'package:flutter/widgets.dart' show IconData;

import '../../l10n/l10n.dart';
import 'native_icons.dart';

enum NativeSurface {
  composerActions(DshGoSurfaces.composerActions, DshGoSurfaces.composerActions),
  messageActions(DshGoSurfaces.messageActions, DshGoSurfaces.messageActions),
  composerStrip(DshGoSurfaces.composerStrip, DshGoSurfaces.composerStrip),
  panel(DshGoSurfaces.panels, DshGoSurfaces.panel),
  composerTools(DshGoSurfaces.composerTools, DshGoSurfaces.composerTools),
  sessionActions(DshGoSurfaces.sessionActions, DshGoSurfaces.sessionActions),
  turnNote(DshGoSurfaces.turnNote, DshGoSurfaces.turnNote);

  const NativeSurface(this.wire, this.invoke);

  final String wire;

  final String invoke;

  String get label => switch (this) {
    composerActions => appL10n.plugslotsSurfaceComposerActions,
    messageActions => appL10n.plugslotsSurfaceMessageActions,
    composerStrip => appL10n.plugslotsSurfaceComposerStrip,
    panel => appL10n.plugslotsSurfacePanel,
    composerTools => appL10n.plugslotsSurfaceComposerTools,
    sessionActions => appL10n.plugslotsSurfaceSessionActions,
    turnNote => appL10n.plugslotsSurfaceTurnNote,
  };

  static NativeSurface? byWire(String wire) => values.where((s) => s.wire == wire).firstOrNull;
}

typedef NativeTurnNote = ({String text, String? tone});

@immutable
class NativeTurnNotes {
  const NativeTurnNotes(this.notes);

  final List<NativeTurnNote> notes;

  String get text => notes.map((note) => note.text).join(' · ');

  @override
  bool operator ==(Object other) => other is NativeTurnNotes && listEquals(other.notes, notes);

  @override
  int get hashCode => Object.hashAll(notes);
}

abstract final class NativeLimits {
  static const actionsPerPlugin = 2;

  static const capsulesTotal = 8;

  static const capsuleLabelMax = 10;

  static const menuLabelMax = 12;

  static const panelTitleMax = 16;

  static const toolLabelMax = 8;

  static const toolsTotal = 8;

  static const turnNotesShown = 2;

  static const turnNoteFeeds = 8;

  static const panelsPerPlugin = 4;

  static const stripTextMax = 24;

  static const toastMax = 40;

  static const tapWindow = Duration(seconds: 3);
}

@immutable
class NativeIssue {
  const NativeIssue(this.pointer, this.message, {this.code = '', this.error = false, this.at});

  factory NativeIssue.fromBridge(DshGoIssue issue, {DateTime? at}) => NativeIssue(
    issue.path,
    nativeIssueText(issue.code, count: issue.count),
    code: issue.code,
    error: issue.isError,
    at: at,
  );

  final String pointer;

  final String message;

  final String code;

  final bool error;

  final DateTime? at;

  @override
  bool operator ==(Object other) =>
      other is NativeIssue && other.pointer == pointer && other.message == message && other.code == code;

  @override
  int get hashCode => Object.hash(pointer, message, code);

  @override
  String toString() => pointer.isEmpty ? message : '$pointer：$message';
}

String nativeIssueText(String code, {int? count}) {
  final l10n = appL10n;
  return switch (code) {
    'invalid-manifest' => l10n.plugslotsCodeInvalidManifest,
    'unsupported-version' || 'needs-app' => l10n.plugslotsIssueNewerProtocol,
    'missing-field' => l10n.plugslotsIssueMissing,
    'invalid-field' || 'bad-request' => l10n.plugslotsCodeInvalidField,
    'duplicate-id' => l10n.plugslotsIssueDuplicate,
    'unknown-field' => l10n.plugslotsCodeUnknownField,
    'unknown-surface' => l10n.plugslotsCodeUnknownSurface,
    'too-many' => l10n.plugslotsCodeTooMany,
    'too-long' || 'too-large' => l10n.plugslotsCodeTooLong,
    'no-handler' => l10n.plugslotsCodeNoHandler,
    'undeclared' => l10n.plugslotsCodeUndeclared,
    'view-file' => l10n.plugslotsCodeViewFile,
    'bad-effect' => l10n.plugslotsCodeBadEffect,
    'unknown-effect' => l10n.plugslotsCodeUnknownEffect,
    'violation' => l10n.plugslotsCodeViolation(count ?? 1),
    'degraded' || 'not-native' => l10n.plugslotsCodeDegraded,
    'timeout' => l10n.plugslotsCodeTimeout,
    'rate-limited' => l10n.plugslotsCodeRateLimited,
    'not-found' => l10n.plugslotsCodeNotFound,
    'plugin-error' || 'error' => l10n.plugslotsCodePluginError,
    'invalid-view' => l10n.plugslotsCodeInvalidView,
    'limit' => l10n.plugslotsCodeLimit,
    'too-many-pending' => l10n.plugslotsCodeTooManyPending,
    'no-stream' || 'disconnected' => l10n.plugslotsCodeNoStream,
    _ => l10n.plugslotsCodeOther,
  };
}

@immutable
class NativeAction {
  const NativeAction({
    required this.package,
    required this.surface,
    required this.id,
    required this.label,
    this.icon,
    this.effects = const [],
  });

  final String package;
  final NativeSurface surface;
  final String id;
  final String label;

  final IconData? icon;

  final List<Map<String, Object?>> effects;

  @override
  bool operator ==(Object other) =>
      other is NativeAction &&
      other.package == package &&
      other.surface == surface &&
      other.id == id &&
      other.label == label &&
      other.icon == icon &&
      listEquals(other.effects.map((e) => '$e').toList(), effects.map((e) => '$e').toList());

  @override
  int get hashCode => Object.hash(package, surface, id, label, icon);
}

@immutable
class NativeStrip {
  const NativeStrip({
    required this.package,
    required this.id,
    this.icon,
    this.text,
    this.panel,
    this.tappable = false,
    this.live = false,
  });

  final String package;
  final String id;

  final String? icon;

  final String? text;

  final String? panel;

  final bool tappable;

  final bool live;

  @override
  bool operator ==(Object other) =>
      other is NativeStrip &&
      other.package == package &&
      other.id == id &&
      other.icon == icon &&
      other.text == text &&
      other.panel == panel &&
      other.tappable == tappable &&
      other.live == live;

  @override
  int get hashCode => Object.hash(package, id, icon, text, panel, tappable, live);
}

@immutable
class NativePanel {
  const NativePanel({
    required this.package,
    required this.id,
    required this.title,
    this.icon,
    this.placement = const {},
    this.live = false,
    this.micro,
    this.sheet = false,
  });

  final String package;
  final String id;
  final String title;

  final bool sheet;

  final String? icon;

  final Set<String> placement;

  final bool live;

  final String? micro;

  @override
  bool operator ==(Object other) =>
      other is NativePanel &&
      other.package == package &&
      other.id == id &&
      other.title == title &&
      other.icon == icon &&
      other.live == live &&
      other.micro == micro &&
      other.sheet == sheet &&
      setEquals(other.placement, placement);

  @override
  int get hashCode => Object.hash(package, id, title, icon, live, micro, Object.hashAllUnordered(placement));
}

@immutable
class NativePlugin {
  const NativePlugin({
    required this.package,
    this.title,
    this.icon,
    this.version,
    this.state = 'ok',
    this.wants = const {},
    this.composerActions = const [],
    this.messageActions = const [],
    this.strips = const [],
    this.panels = const [],
    this.composerTools = const [],
    this.sessionActions = const [],
    this.turnNotes = const [],
    this.issues = const [],
    this.declared = const {},
    this.capabilities = const {},
    this.media = const [],
    this.micro = const [],
    this.overlays = const [],
  });

  final String package;

  final String? title;

  final String? icon;
  final String? version;

  final String state;

  final Set<String> wants;
  final List<NativeAction> composerActions;
  final List<NativeAction> messageActions;
  final List<NativeStrip> strips;
  final List<NativePanel> panels;
  final List<NativeAction> composerTools;
  final List<NativeAction> sessionActions;

  final List<String> turnNotes;

  final List<NativeIssue> issues;

  final Set<NativeSurface> declared;

  final Set<String> capabilities;
  final List<String> media;
  final List<String> micro;
  final List<DshGoOverlay> overlays;

  bool get native => state == 'ok';

  bool get wantsDraft => wants.contains('draft');
  bool get wantsClipboard => wants.contains('clipboard');
  bool get wantsMessage => wants.contains('message');

  bool get isEmpty =>
      composerTools.isEmpty &&
      sessionActions.isEmpty &&
      turnNotes.isEmpty &&
      composerActions.isEmpty &&
      messageActions.isEmpty &&
      strips.isEmpty &&
      panels.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is NativePlugin &&
      other.package == package &&
      other.title == title &&
      other.icon == icon &&
      other.version == version &&
      other.state == state &&
      setEquals(other.wants, wants) &&
      listEquals(other.composerActions, composerActions) &&
      listEquals(other.messageActions, messageActions) &&
      listEquals(other.strips, strips) &&
      listEquals(other.panels, panels) &&
      listEquals(other.composerTools, composerTools) &&
      listEquals(other.sessionActions, sessionActions) &&
      listEquals(other.turnNotes, turnNotes) &&
      listEquals(other.issues, issues) &&
      setEquals(other.declared, declared) &&
      setEquals(other.capabilities, capabilities) &&
      listEquals(other.media, media) &&
      listEquals(other.micro, micro) &&
      listEquals(other.overlays, overlays);

  @override
  int get hashCode => Object.hash(
    package,
    title,
    state,
    Object.hashAll(composerActions),
    Object.hashAll(messageActions),
    Object.hashAll(strips),
    Object.hashAll(panels),
    Object.hashAll(issues),
  );
}

@immutable
class NativeContributions {
  const NativeContributions({this.rev, this.plugins = const []});

  static const empty = NativeContributions();

  final String? rev;
  final List<NativePlugin> plugins;

  NativePlugin? plugin(String package) => plugins.where((p) => p.package == package).firstOrNull;

  bool get isEmpty => plugins.every((p) => p.isEmpty);

  @override
  bool operator ==(Object other) =>
      other is NativeContributions && other.rev == rev && listEquals(other.plugins, plugins);

  @override
  int get hashCode => Object.hash(rev, Object.hashAll(plugins));
}

NativeContributions nativeContributionsFrom(DshGoContributions raw, {Set<String> features = const {}}) {
  final seen = <String>{};
  return NativeContributions(
    rev: raw.rev,
    plugins: [
      for (final p in raw.plugins)
        if (seen.add(p.pkg)) _plugin(p, features),
    ],
  );
}

NativePlugin _plugin(DshGoPlugin p, Set<String> features) {
  final issues = [for (final i in p.issues) NativeIssue.fromBridge(i)];
  if (!p.native) {
    return NativePlugin(
      package: p.pkg,
      title: p.title,
      icon: p.icon,
      version: p.version,
      state: p.state == 'ok' ? 'invalid' : p.state,
      issues: issues,
    );
  }

  String cut(String text, int max) {
    final clean = text.replaceAll(RegExp(r'[\u0000-\u001f\u007f]+'), ' ').trim();
    final runes = clean.runes.toList();
    return runes.length <= max ? clean : String.fromCharCodes(runes.take(max));
  }

  List<NativeAction> actions(NativeSurface surface, List<DshGoAction> declared, int labelMax) => [
    for (final a
        in declared.where((a) => a.ready && a.requires.every(features.contains)).take(NativeLimits.actionsPerPlugin))
      if (cut(a.label, labelMax) case final label when label.isNotEmpty)
        NativeAction(
          package: p.pkg,
          surface: surface,
          id: a.id,
          label: label,
          icon: nativeIcon(a.icon),
          effects: a.effects,
        ),
  ];

  final strips = [
    for (final s in p.strips.where((s) => s.ready).take(1))
      NativeStrip(
        package: p.pkg,
        id: s.id,
        icon: s.icon,
        text: s.text,
        panel: s.panel,
        tappable: s.tappable || s.panel != null,
        live: s.live,
      ),
  ];

  final panels = [
    for (final panel in p.panels.where((x) => x.ready).take(NativeLimits.panelsPerPlugin))
      if ({
            for (final where in panel.placement)
              if (where == DshGoPanel.sessionTab ||
                  where == DshGoPanel.features ||
                  where == DshGoPanel.chatPanel ||
                  where == DshGoPanel.pluginPage)
                where,
          }
          case final placement when placement.isNotEmpty)
        NativePanel(
          package: p.pkg,
          id: panel.id,
          title: cut(panel.title, NativeLimits.panelTitleMax),
          icon: panel.icon,
          placement: placement,
          live: panel.live,
          micro: p.capabilities.contains('micro') && p.micro.contains(panel.micro) ? panel.micro : null,
          sheet: panel.presentation == DshGoPanel.sheet,
        ),
  ];

  final composer = actions(NativeSurface.composerActions, p.composerActions, NativeLimits.capsuleLabelMax);
  final menu = actions(NativeSurface.messageActions, p.messageActions, NativeLimits.menuLabelMax);
  final tools = actions(NativeSurface.composerTools, p.composerTools, NativeLimits.toolLabelMax);
  final sessionActions = actions(NativeSurface.sessionActions, p.sessionActions, NativeLimits.menuLabelMax);
  final turnNotes = p.turnNotes.take(1).toList();
  return NativePlugin(
    package: p.pkg,
    title: p.title,
    icon: p.icon,
    version: p.version,
    wants: {
      for (final w in p.wants)
        if (w == 'draft' || w == 'clipboard' || w == 'message') w,
    },
    composerActions: List.unmodifiable(composer),
    messageActions: List.unmodifiable(menu),
    strips: List.unmodifiable(strips),
    panels: List.unmodifiable(panels),
    composerTools: List.unmodifiable(tools),
    sessionActions: List.unmodifiable(sessionActions),
    turnNotes: List.unmodifiable(turnNotes),
    issues: List.unmodifiable(issues),
    declared: {
      if (composer.isNotEmpty) NativeSurface.composerActions,
      if (menu.isNotEmpty) NativeSurface.messageActions,
      if (strips.isNotEmpty) NativeSurface.composerStrip,
      if (panels.isNotEmpty) NativeSurface.panel,
      if (tools.isNotEmpty) NativeSurface.composerTools,
      if (sessionActions.isNotEmpty) NativeSurface.sessionActions,
      if (turnNotes.isNotEmpty) NativeSurface.turnNote,
    },
    capabilities: p.capabilities,
    media: p.capabilities.contains('audio') ? p.media : const [],
    micro: p.capabilities.contains('micro') ? p.micro : const [],
    overlays: p.capabilities.contains('overlay') ? p.overlays : const [],
  );
}
