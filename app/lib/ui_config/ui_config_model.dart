import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;


@immutable
sealed class UiAction {
  const UiAction();

  Map<String, Object?> toJson();
}

final class UiSendAction extends UiAction {
  const UiSendAction(this.text);

  final String text;

  @override
  Map<String, Object?> toJson() => {'type': 'send', 'text': text};

  @override
  bool operator ==(Object other) => other is UiSendAction && other.text == text;

  @override
  int get hashCode => Object.hash(UiSendAction, text);
}

final class UiOpenAction extends UiAction {
  const UiOpenAction(this.page);

  final String page;

  @override
  Map<String, Object?> toJson() => {'type': 'open', 'page': page};

  @override
  bool operator ==(Object other) => other is UiOpenAction && other.page == page;

  @override
  int get hashCode => Object.hash(UiOpenAction, page);
}

final class UiCommandAction extends UiAction {
  const UiCommandAction(this.name, {this.args});

  final String name;
  final String? args;

  String get line => args == null ? '/$name' : '/$name $args';

  @override
  Map<String, Object?> toJson() => {'type': 'command', 'name': name, 'args': ?args};

  @override
  bool operator ==(Object other) => other is UiCommandAction && other.name == name && other.args == args;

  @override
  int get hashCode => Object.hash(UiCommandAction, name, args);
}

final class UiLinkAction extends UiAction {
  const UiLinkAction(this.url);

  final Uri url;

  @override
  Map<String, Object?> toJson() => {'type': 'link', 'url': url.toString()};

  @override
  bool operator ==(Object other) => other is UiLinkAction && other.url == url;

  @override
  int get hashCode => Object.hash(UiLinkAction, url);
}


enum UiHeaderBuiltin { newChat, detail, schedule, agents, model }

@immutable
sealed class UiHeaderItem {
  const UiHeaderItem();

  Object toJson();
}

final class UiHeaderBuiltinItem extends UiHeaderItem {
  const UiHeaderBuiltinItem(this.builtin);

  final UiHeaderBuiltin builtin;

  @override
  Object toJson() => builtin.name;

  @override
  bool operator ==(Object other) => other is UiHeaderBuiltinItem && other.builtin == builtin;

  @override
  int get hashCode => Object.hash(UiHeaderBuiltinItem, builtin);
}

final class UiHeaderCustomItem extends UiHeaderItem {
  const UiHeaderCustomItem({required this.id, required this.icon, required this.label, required this.action});

  final String id;

  final String icon;
  final String label;
  final UiAction action;

  @override
  Object toJson() => {'id': id, 'icon': icon, 'label': label, 'action': action.toJson()};

  @override
  bool operator ==(Object other) =>
      other is UiHeaderCustomItem &&
      other.id == id &&
      other.icon == icon &&
      other.label == label &&
      other.action == action;

  @override
  int get hashCode => Object.hash(UiHeaderCustomItem, id, icon, label, action);
}

@immutable
class UiQuickAction {
  const UiQuickAction({required this.label, required this.action});

  final String label;
  final UiAction action;

  Map<String, Object?> toJson() => {'label': label, 'action': action.toJson()};

  @override
  bool operator ==(Object other) => other is UiQuickAction && other.label == label && other.action == action;

  @override
  int get hashCode => Object.hash(label, action);
}

@immutable
class UiSuggestion {
  const UiSuggestion({required this.title, this.subtitle, required this.action});

  final String title;
  final String? subtitle;
  final UiAction action;

  Map<String, Object?> toJson() => {'title': title, 'subtitle': ?subtitle, 'action': action.toJson()};

  @override
  bool operator ==(Object other) =>
      other is UiSuggestion && other.title == title && other.subtitle == subtitle && other.action == action;

  @override
  int get hashCode => Object.hash(title, subtitle, action);
}

@immutable
class UiShortcut {
  const UiShortcut({required this.keys, required this.action});

  final String keys;
  final UiAction action;

  bool get ctrl => keys.split('+').contains('ctrl');
  bool get alt => keys.split('+').contains('alt');
  bool get shift => keys.split('+').contains('shift');

  String get key => keys.split('+').last;

  Map<String, Object?> toJson() => {'keys': keys, 'action': action.toJson()};

  @override
  bool operator ==(Object other) => other is UiShortcut && other.keys == keys && other.action == action;

  @override
  int get hashCode => Object.hash(keys, action);
}

enum UiDrawerGroup { pinned, folders, today, yesterday, thisWeek, earlier }

enum UiDrawerSort { activity, created }

enum UiDrawerFilter { all, running, pending, unread }

enum UiDensity { compact, comfortable }

enum UiHideItem { turnFooter, tokenCount, reasoningDetails, activityStrip, whaleTail, todoPill, goalBar, pluginCapsule }

enum UiThemeMode { system, light, dark }

enum UiPetPosition {
  topLeft('top-left'),
  topRight('top-right'),
  bottomLeft('bottom-left'),
  bottomRight('bottom-right');

  const UiPetPosition(this.wire);

  final String wire;
}

enum UiSeatMode { native, island, web, hidden }

@immutable
class UiAccent {
  const UiAccent.preset(String this.presetId) : rgb = null;

  const UiAccent.color(int this.rgb) : presetId = null;

  final String? presetId;
  final int? rgb;

  Object toJson() => presetId ?? '#${rgb!.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  @override
  bool operator ==(Object other) => other is UiAccent && other.presetId == presetId && other.rgb == rgb;

  @override
  int get hashCode => Object.hash(presetId, rgb);
}

@immutable
class UiPetSpec {
  const UiPetSpec({this.id, this.position, this.quiet});

  final String? id;
  final UiPetPosition? position;
  final bool? quiet;

  Map<String, Object?> toJson() => {'id': ?id, 'position': ?position?.wire, 'quiet': ?quiet};

  @override
  bool operator ==(Object other) =>
      other is UiPetSpec && other.id == id && other.position == position && other.quiet == quiet;

  @override
  int get hashCode => Object.hash(id, position, quiet);
}


@immutable
class UiSettingKey {
  const UiSettingKey._(this.id);

  final String id;

  static const headerActions = UiSettingKey._('header.actions');
  static const quickActions = UiSettingKey._('composer.quickActions');
  static const suggestions = UiSettingKey._('emptyState.suggestions');
  static const drawerGroups = UiSettingKey._('drawer.groups');
  static const drawerSort = UiSettingKey._('drawer.sort');
  static const drawerFilter = UiSettingKey._('drawer.filter');
  static const density = UiSettingKey._('density');
  static const themeMode = UiSettingKey._('theme.mode');

  static const accent = UiSettingKey._('theme.accent');
  static const pet = UiSettingKey._('pet');
  static const shortcuts = UiSettingKey._('shortcuts');

  static UiSettingKey hide(UiHideItem item) => UiSettingKey._('hide.${item.name}');

  static UiSettingKey seat(String slot, String package) => UiSettingKey._('plugins.seats|$slot|$package');

  static UiSettingKey fromId(String id) => UiSettingKey._(id);

  @override
  bool operator ==(Object other) => other is UiSettingKey && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'UiSettingKey($id)';
}

@immutable
class UiConfigEntry {
  const UiConfigEntry({required this.key, required this.pointer, required this.value});

  final UiSettingKey key;

  final String pointer;

  final Object? value;

  String get hash => sha256.convert(utf8.encode(_canonical(value))).toString().substring(0, 16);

  String get display {
    final v = value;
    final text = v is String ? v : jsonEncode(v);
    final runes = text.runes.toList();
    return runes.length <= 200 ? text : '${String.fromCharCodes(runes.take(199))}…';
  }

  @override
  bool operator ==(Object other) =>
      other is UiConfigEntry && other.key == key && other.pointer == pointer && other.hash == hash;

  @override
  int get hashCode => Object.hash(key, pointer, hash);
}

String _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((k) => '$k').toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${_canonical(value[k])}').join(',')}}';
  }
  if (value is List) return '[${value.map(_canonical).join(',')}]';
  return jsonEncode(value);
}


@immutable
class UiConfig {
  const UiConfig({
    this.headerActions,
    this.quickActions,
    this.suggestions,
    this.drawerGroups,
    this.drawerSort,
    this.drawerFilter,
    this.density,
    this.hide = const [],
    this.themeMode,
    this.accent,
    this.pet,
    this.shortcuts,
    this.seats = const {},
    this.entries = const {},
  });

  static const empty = UiConfig();

  final List<UiHeaderItem>? headerActions;
  final List<UiQuickAction>? quickActions;
  final List<UiSuggestion>? suggestions;

  final List<UiDrawerGroup>? drawerGroups;
  final UiDrawerSort? drawerSort;

  final UiDrawerFilter? drawerFilter;
  final UiDensity? density;
  final List<UiHideItem> hide;
  final UiThemeMode? themeMode;
  final UiAccent? accent;
  final UiPetSpec? pet;
  final List<UiShortcut>? shortcuts;

  final Map<String, Map<String, UiSeatMode>> seats;

  final Map<UiSettingKey, UiConfigEntry> entries;

  bool get isEmpty => entries.isEmpty;

  int get appliedCount => entries.length;

  bool hides(UiHideItem item) => hide.contains(item);

  UiConfig without(Set<UiSettingKey> keys) {
    if (keys.isEmpty || !keys.any(entries.containsKey)) return this;
    bool keep(UiSettingKey key) => !keys.contains(key);
    return UiConfig(
      headerActions: keep(UiSettingKey.headerActions) ? headerActions : null,
      quickActions: keep(UiSettingKey.quickActions) ? quickActions : null,
      suggestions: keep(UiSettingKey.suggestions) ? suggestions : null,
      drawerGroups: keep(UiSettingKey.drawerGroups) ? drawerGroups : null,
      drawerSort: keep(UiSettingKey.drawerSort) ? drawerSort : null,
      drawerFilter: keep(UiSettingKey.drawerFilter) ? drawerFilter : null,
      density: keep(UiSettingKey.density) ? density : null,
      hide: [
        for (final item in hide)
          if (keep(UiSettingKey.hide(item))) item,
      ],
      themeMode: keep(UiSettingKey.themeMode) ? themeMode : null,
      accent: keep(UiSettingKey.accent) ? accent : null,
      pet: keep(UiSettingKey.pet) ? pet : null,
      shortcuts: keep(UiSettingKey.shortcuts) ? shortcuts : null,
      seats: {
        for (final MapEntry(key: slot, value: packages) in seats.entries)
          if ({
                for (final MapEntry(key: package, value: mode) in packages.entries)
                  if (keep(UiSettingKey.seat(slot, package))) package: mode,
              }
              case final kept when kept.isNotEmpty)
            slot: kept,
      },
      entries: {
        for (final MapEntry(:key, :value) in entries.entries)
          if (keep(key)) key: value,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UiConfig &&
      other.entries.length == entries.length &&
      entries.entries.every((e) => other.entries[e.key] == e.value) &&
      listEquals(other.hide, hide);

  @override
  int get hashCode => Object.hashAllUnordered(entries.values);
}


enum UiIssueKind {
  fatal,

  invalid,

  ignored,

  adjusted;

  bool get dropsSomething => this != adjusted;
}

@immutable
class UiConfigIssue {
  const UiConfigIssue(this.pointer, this.message, this.kind);

  final String pointer;
  final String message;
  final UiIssueKind kind;

  bool get fatal => kind == UiIssueKind.fatal;

  String get line => pointer.isEmpty ? message : '$pointer：$message';

  Map<String, Object?> toJson() => {'pointer': pointer, 'kind': kind.name, 'message': message};

  @override
  bool operator ==(Object other) =>
      other is UiConfigIssue && other.pointer == pointer && other.message == message && other.kind == kind;

  @override
  int get hashCode => Object.hash(pointer, message, kind);

  @override
  String toString() => 'UiConfigIssue(${kind.name} $line)';
}

@immutable
class UiConfigLoad {
  const UiConfigLoad({
    required this.config,
    this.issues = const [],
    required this.readAt,
    this.sourceVersion,
    this.fromLastGood = false,
  });

  final UiConfig config;
  final List<UiConfigIssue> issues;
  final DateTime readAt;

  final String? sourceVersion;

  final bool fromLastGood;

  bool get fatal => issues.any((i) => i.fatal);

  int get notAppliedCount => issues.where((i) => i.kind.dropsSomething).length;

  int get appliedCount => fatal ? 0 : config.appliedCount;
}
