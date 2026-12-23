import 'dart:ui' show Locale;

import '../../../l10n/l10n.dart';
import '../../../state/engine_settings_state.dart';
import '../../../state/plugin_config/plugin_config_api.dart';
import '../../engine_settings/schema_fields.dart';
import '../../engine_settings/schema_form.dart' show SchemaFieldSpec, SchemaFormSection, schemaSections;

enum ConfigTier {
  primary,

  regular,

  advanced,
}

final _plumbingKey = RegExp(
  r'(Ms|Millis|Seconds|Sec|Bytes|Tokens|Timeout|Interval|Threshold|Padding|Grace|Retries|Retry|Backoff|'
  r'Concurrency|Pending|Probe|Buffer|Cache|Ttl|TTL|Debug|Verbose|Log|Logs|Path|Root|Dir|Directory|File|Origin|'
  r'Origins|Endpoint|Endpoints)$',
);
final _plumbingPrefix = RegExp(r'^(max|min|debug|verbose|log)([A-Z_]|$)');

bool _hasWorkingDefault(SchemaNode node) {
  final meta = node.effective.meta;
  if (meta.hasDefault && meta.defaultValue != null) return true;
  return node.meta.hasDefault && node.meta.defaultValue != null;
}

ConfigTier configTierOf(String key, SchemaNode node, {bool live = false}) {
  final kind = kindOf(node);
  final meta = node.effective.meta;
  final required = (meta.required || node.meta.required) && !_hasWorkingDefault(node);
  if (kind == FieldKind.secret || required) return ConfigTier.primary;
  final badges = {...meta.badges, ...node.meta.badges};
  if (badges.contains('deprecated')) return ConfigTier.advanced;
  final plumbing = _plumbingKey.hasMatch(key) || _plumbingPrefix.hasMatch(key);
  if (plumbing && !live) return ConfigTier.advanced;
  final unit = kind == FieldKind.number ? unitFor(key, node) : FieldUnit.plain;
  if (unit != FieldUnit.plain && unit != FieldUnit.ratio && !live) return ConfigTier.advanced;
  if (live || kind == FieldKind.toggle || kind == FieldKind.choice) return ConfigTier.primary;
  return ConfigTier.regular;
}

const _foldFrom = 7;
const _minFolded = 3;

bool declaresCollapse(SchemaNode root) {
  final seen = <SchemaNode>{};
  bool walk(SchemaNode source, int depth) {
    final node = source.effective;
    if (depth > 32 || !seen.add(node)) return false;
    if (source.meta.collapse || node.meta.collapse) return true;
    return [...node.dict.values, ...node.list, ?node.inner].any((child) => walk(child, depth + 1));
  }

  return walk(root, 0);
}

class PluginConfigLayout {
  const PluginConfigLayout({
    required this.sections,
    this.advanced = const [],
    this.fieldCount = 0,
    this.authored = false,
  });

  final List<SchemaFormSection> sections;

  final List<SchemaFormSection> advanced;

  final int fieldCount;

  final bool authored;

  int get advancedCount => advanced.fold(0, (n, s) => n + s.fields.length);

  bool get isEmpty => sections.every((s) => s.fields.isEmpty) && advanced.isEmpty;
}

String configSearchText(SchemaFieldSpec field, SchemaNode node) {
  final copy = field.copy;
  return [
    labelFor(field.key, node, copy),
    ?hintFor(node, copy),
    ?(node.meta.description ?? node.effective.meta.description)?.values.values.join('\n'),
    field.key,
    humanizeKey(field.key),
    field.path.join('.'),
    if (kindOf(node) == FieldKind.choice) for (final (_, label) in choicesFor(node, copy)) label,
  ].join('\n').toLowerCase();
}

PluginConfigLayout pluginConfigLayout(
  PluginConfigForm form, {
  Map<String, FieldCopy> copy = const {},
  String query = '',
}) {
  final view = form.view;
  final sections = schemaSections(view, copy: copy);
  SchemaNode? nodeOf(SchemaFieldSpec f) => f.fallbackNode ?? schemaAt(view.schema, f.path);
  final drawn = [
    for (final section in sections)
      SchemaFormSection(
        title: section.title,
        footer: section.footer,
        fields: [
          for (final f in section.fields)
            if (nodeOf(f) case final node? when f.fallbackNode != null || kindOf(node) != FieldKind.hidden) f,
        ],
      ),
  ];
  final count = drawn.fold(0, (n, s) => n + s.fields.length);

  final terms = query.trim().toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  if (terms.isNotEmpty) {
    bool matches(SchemaFieldSpec f) {
      final node = nodeOf(f);
      if (node == null) return false;
      final text = configSearchText(f, node);
      return terms.every(text.contains);
    }

    return PluginConfigLayout(
      fieldCount: count,
      sections: [
        for (final s in drawn)
          if (s.fields.where(matches).toList() case final fields when fields.isNotEmpty)
            SchemaFormSection(title: s.title, fields: fields),
      ],
    );
  }

  ConfigTier tier(SchemaFieldSpec f) {
    final node = nodeOf(f);
    if (node == null || f.fallbackNode != null) return ConfigTier.regular;
    return configTierOf(f.key, node, live: !form.allLive && form.isLive(f.path));
  }

  final tiers = {for (final s in drawn) for (final f in s.fields) f.ref.key: tier(f)};
  final folded = tiers.values.where((t) => t == ConfigTier.advanced).length;
  final authored = declaresCollapse(view.schema);
  final fold = !authored && count >= _foldFrom && folded >= _minFolded && folded < count;
  List<SchemaFieldSpec> ordered(List<SchemaFieldSpec> fields) => [
    for (final t in ConfigTier.values)
      for (final f in fields)
        if (tiers[f.ref.key] == t && (!fold || t != ConfigTier.advanced)) f,
  ];
  return PluginConfigLayout(
    fieldCount: count,
    authored: authored,
    sections: [
      for (final s in drawn)
        if (ordered(s.fields) case final fields when fields.isNotEmpty)
          SchemaFormSection(title: s.title, footer: s.footer, fields: fields),
    ],
    advanced: [
      if (fold)
        for (final s in drawn)
          if (s.fields.where((f) => tiers[f.ref.key] == ConfigTier.advanced).toList() case final fields
              when fields.isNotEmpty)
            SchemaFormSection(title: s.title, fields: fields),
    ],
  );
}

PluginConfigLayout cachedPluginConfigLayout(
  PluginConfigForm form, {
  Map<String, FieldCopy> copy = const {},
  String query = '',
}) {
  final layouts = _layouts[form.view.schema] ??= {};
  final key = (form.ns, form.allLive, copy, query.trim().toLowerCase(), AppLocale.current);
  if (layouts[key] case final layout?) return layout;
  if (key.$4.isNotEmpty) layouts.removeWhere((k, _) => k.$4.isNotEmpty);
  return layouts[key] = pluginConfigLayout(form, copy: copy, query: query);
}

final _layouts = Expando<Map<(String, bool, Map<String, FieldCopy>, String, Locale), PluginConfigLayout>>(
  'pluginConfigLayout',
);

String get advancedGroupTitle => appL10n.pluginConfigAdvanced;
