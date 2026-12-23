import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../plugins/seams/seat_models.dart';
import 'island_handle.dart' show IslandTiming;

enum IslandStretch {
  scroller,

  child,

  parent,

  none,

  common;

  static IslandStretch? tryParse(Object? v) => switch (v) {
    'scroller' => scroller,
    'child' => child,
    'parent' => parent,
    'none' => none,
    'common' => common,
    _ => null,
  };
}

@immutable
class IslandRecipe {
  const IslandRecipe({
    required this.forms,
    required this.open,
    this.stretch = IslandStretch.scroller,
    this.padX = 16,
    this.padY = 16,
    this.session = false,
    this.ready,
    this.slots,
  });

  final Set<IslandForm> forms;

  final String open;
  final IslandStretch stretch;
  final double padX;
  final double padY;

  final bool session;

  final Duration? ready;

  final List<String>? slots;

  List<String> slotsFor(String key) => slots ?? [key];
}

@immutable
class IslandRecipeBook {
  const IslandRecipeBook({
    this.version = 1,
    this.release,
    this.labels = const {},
    this.officialSettings = const {},
    this.officialPanels = const {},
    this.officialRightbar = const {},
    this.slots = const {},
  });

  factory IslandRecipeBook.parse(String source) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return const IslandRecipeBook();
    }
    if (json is! Map) return const IslandRecipeBook();
    final labels = <String, List<String>>{};
    if (json['labels'] case final Map raw) {
      for (final MapEntry(:key, :value) in raw.entries) {
        if (key is String && value is List) labels[key] = [...value.whereType<String>()];
      }
    }
    Set<String> strings(Object? v) => v is List ? {...v.whereType<String>()} : const {};
    final official = json['official'] is Map ? json['official'] as Map : const {};
    final slots = <String, IslandRecipe>{};
    if (json['slots'] case final Map raw) {
      for (final MapEntry(:key, :value) in raw.entries) {
        if (key is! String || value is! Map) continue;
        final forms = <IslandForm>{
          if (value['forms'] case final List f)
            for (final name in f) ?IslandForm.values.where((v) => v.name == name).firstOrNull,
        };
        final open = value['open'];
        final stretch = IslandStretch.tryParse(value['stretch']) ?? IslandStretch.scroller;
        if (forms.isEmpty || open is! String) continue;
        final pad = value['pad'];
        double padAt(int i) => pad is List && pad.length > i && pad[i] is num ? (pad[i] as num).toDouble() : 16;
        final together = value['slots'] is List ? [...(value['slots'] as List).whereType<String>()] : null;
        slots[key] = IslandRecipe(
          forms: forms,
          open: open,
          stretch: stretch,
          padX: padAt(0),
          padY: padAt(1),
          session: value['session'] == true,
          ready: IslandTiming.named(value['ready']),
          slots: together == null || together.isEmpty ? null : List.unmodifiable(together),
        );
      }
    }
    final version = json['version'];
    final release = json['release'];
    return IslandRecipeBook(
      version: version is int ? version : 1,
      release: release is String ? release : null,
      labels: labels,
      officialSettings: strings(official['settings']),
      officialPanels: strings(official['panels']),
      officialRightbar: strings(official['rightbar']),
      slots: slots,
    );
  }

  final int version;

  final String? release;
  final Map<String, List<String>> labels;
  final Set<String> officialSettings;
  final Set<String> officialPanels;
  final Set<String> officialRightbar;
  final Map<String, IslandRecipe> slots;

  IslandRecipe? recipeFor(String slot) => slots[slot];

  IslandRecipeBook withSlots(Map<String, IslandRecipe> extra) => IslandRecipeBook(
    version: version,
    release: release,
    labels: labels,
    officialSettings: officialSettings,
    officialPanels: officialPanels,
    officialRightbar: officialRightbar,
    slots: {...slots, ...extra},
  );

  bool supports(IslandSpec spec, {List<String> labels = const []}) =>
      spec.form == IslandForm.probe || targetFor(spec, labels: labels) != null;

  Map<String, Object?>? targetFor(IslandSpec spec, {List<String> labels = const []}) {
    if (spec.form == IslandForm.probe) return const {};
    final recipe = slots[spec.slot];
    if (recipe == null || !recipe.forms.contains(spec.form)) return null;
    final session = spec.sessionId;
    if (recipe.session && (session == null || session.isEmpty)) return null;
    final cell = spec.cell ?? '';
    final names = [
      for (final l in labels)
        if (l.replaceAll(RegExp(r'\s+'), ' ').trim() case final clean when clean.isNotEmpty) clean,
    ];
    Map<String, Object?> at({Map<String, Object?>? web, Map<String, Object?>? then}) => {
      if (recipe.session) 'session': session,
      'web': ?web,
      'then': ?then,
    };
    switch (recipe.open) {
      case 'settings':
        if (cell.isEmpty) return at(web: {'settings': 'general'});
        if (officialSettings.contains(cell)) return at(web: {'settings': cell});
        if (names.isEmpty) return null;
        return at(web: {'settings': true}, then: {'settings': names});
      case 'sidebar':
        if (spec.package == null || spec.package!.isEmpty || cell.isEmpty) return null;
        return at(web: {'sidebar': true}, then: {'sidebar': true});
      case 'settings-plugins':
        if (spec.package == null || spec.package!.isEmpty || cell.isEmpty) return null;
        return at(web: {'settings': 'plugins'}, then: {'settingsPlugin': cell});
      case 'plugin-detail':
        final package = spec.package;
        if (package == null || package.isEmpty || cell.isEmpty) return null;
        return at(web: {'panel': 'plugins'}, then: {'plugin': package});
      case 'settings-general':
        return at(web: {'settings': 'general'});
      case 'plugin':
        final package = cell.isNotEmpty ? cell : spec.package;
        if (package == null || package.isEmpty) return null;
        return at(web: {'panel': 'plugins'}, then: {'plugin': package});
      case 'plugin-row':
        final hash = cell.indexOf('#');
        if (hash <= 0 || hash == cell.length - 1) return null;
        return at(
          web: {'panel': 'plugins'},
          then: {'plugin': cell.substring(0, hash), 'row': cell.substring(hash + 1)},
        );
      case 'panel':
        if (officialPanels.contains(cell)) return at(web: {'panel': cell});
        if (names.isEmpty) return null;
        return at(then: {'panel': names});
      case 'rightbar':
        if (officialRightbar.contains(cell)) return at(web: {'rightbar': cell});
        if (cell.isEmpty) return null;
        return at(then: {'rightbar': names});
      case 'session-view':
        if (cell.isEmpty || names.isEmpty) return null;
        return at(
          then: {
            'view': {'id': cell, 'names': names},
          },
        );
      case 'session':
        return at();
      case 'none':
        return at();
    }
    return null;
  }
}
