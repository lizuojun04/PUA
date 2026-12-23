import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:dsh_client/dsh_client.dart' show PluginBundle;

import '../l10n/l10n.dart';

class DshWebTarget {
  const DshWebTarget({
    this.sessionId,
    this.panel,
    this.settings,
    this.settingsSection,
    this.settingsPackage,
    this.settingsLabels = const [],
    this.pluginItem = const [],
    this.pluginsTab,
    this.rightbar,
    this.sidebar = false,
    this.newSession = false,
  });

  final String? sessionId;

  final DshWebPanel? panel;

  final DshWebSettings? settings;

  final String? settingsSection;
  final String? settingsPackage;
  final List<String> settingsLabels;

  final List<String> pluginItem;

  final String? pluginsTab;

  List<String> get _pluginLabels => _labelsOf(pluginItem);

  static List<String> _labelsOf(List<String> values) => {
    for (final label in values)
      if (label.replaceAll(RegExp(r'\s+'), ' ').trim() case final clean when clean.isNotEmpty) clean,
  }.toList();

  final DshWebRightbar? rightbar;

  final bool sidebar;

  final bool newSession;

  bool get isHome =>
      sessionId == null &&
      panel == null &&
      settings == null &&
      settingsSection == null &&
      _pluginLabels.isEmpty &&
      rightbar == null &&
      !sidebar &&
      !newSession;

  Map<String, Object?> toJson() => {
    'session': ?sessionId,
    'panel': ?panel?.key,
    'settings': ?(settingsSection ?? settings?.key),
    'settingsPackage': ?settingsPackage,
    if (settingsSection != null && _labelsOf(settingsLabels).isNotEmpty) 'settingsLabels': _labelsOf(settingsLabels),
    if (_pluginLabels case final labels when labels.isNotEmpty) 'pluginItem': labels,
    'pluginsTab': ?pluginsTab,
    'rightbar': ?rightbar?.key,
    if (sidebar) 'sidebar': true,
    if (newSession) 'newSession': true,
  };

  String get openScript {
    final target = toJson();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && newSession) target['confirmNewSession'] = true;
    return 'window.__dshAppOpen && window.__dshAppOpen(${jsonEncode(target)});';
  }

  DshWebTarget inSession(String? sessionId) => _copy(sessionId: sessionId, pluginItem: pluginItem);

  DshWebTarget withPluginNames(Iterable<PluginBundle>? bundles) {
    if (bundles == null || pluginItem.isEmpty) return this;
    final names = [..._pluginLabels];
    for (final label in _pluginLabels) {
      for (final bundle in bundles) {
        if (bundle.name == label || !bundle.rows.any((row) => row.rowId == label)) continue;
        for (final name in [...?bundle.meta?.title?.all, bundle.name]) {
          if (!names.contains(name)) names.add(name);
        }
      }
    }
    return names.length == _pluginLabels.length ? this : _copy(sessionId: sessionId, pluginItem: names);
  }

  DshWebTarget _copy({required String? sessionId, required List<String> pluginItem}) => DshWebTarget(
    sessionId: sessionId,
    panel: panel,
    settings: settings,
    settingsSection: settingsSection,
    settingsPackage: settingsPackage,
    settingsLabels: settingsLabels,
    pluginItem: pluginItem,
    pluginsTab: pluginsTab,
    rightbar: rightbar,
    sidebar: sidebar,
    newSession: newSession,
  );

  @override
  bool operator ==(Object other) => other is DshWebTarget && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;

  @override
  String toString() => 'DshWebTarget(${jsonEncode(toJson())})';
}

enum DshWebPanel {
  plugins('plugins'),
  schedules('schedules'),
  cordis('cordis');

  const DshWebPanel(this.key);
  final String key;
}

enum DshWebSettings {
  general('general'),
  models('models'),
  agentPresets('agent-presets'),
  account('account');

  const DshWebSettings(this.key);
  final String key;
}

enum DshWebRightbar {
  files('files'),
  terminal('terminal');

  const DshWebRightbar(this.key);
  final String key;
}

class DshWebOpenResult {
  const DshWebOpenResult({required this.ok, this.step});

  static DshWebOpenResult? parse(String message) {
    try {
      final json = jsonDecode(message);
      if (json is! Map) return null;
      final step = json['step'];
      return DshWebOpenResult(ok: json['ok'] == true, step: step is String ? step : null);
    } on FormatException {
      return null;
    }
  }

  final bool ok;
  final String? step;

  String? get problem => ok
      ? null
      : switch (step) {
          'session' => appL10n.webTargetSessionMissing,
          'boot' => appL10n.webTargetNotLoaded,
          'settings' => appL10n.webTargetSettingsMissing,
          'pluginItem' => appL10n.webTargetPluginMissing,
          'pluginsTab' => appL10n.webTargetTabMissing,
          'rightbar' => appL10n.webTargetSidebarFailed,
          'cordis' => appL10n.webTargetCordisMissing,
          'newSession' => appL10n.webTargetNewChatFailed,
          _ => appL10n.webTargetPageFailed,
        };
}
