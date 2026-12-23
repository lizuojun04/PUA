library;

import 'dart:collection';

import 'background_session_read.dart';
import 'features_api.dart';
import 'json.dart';
import 'plugins_api.dart';
import 'session_api.dart';


class SchemaMeta {
  const SchemaMeta({
    this.defaultValue,
    this.hasDefault = false,
    this.required = false,
    this.hidden = false,
    this.disabled = false,
    this.collapse = false,
    this.loose = false,
    this.volatile = false,
    this.role,
    this.extra,
    this.title,
    this.description,
    this.comment,
    this.link,
    this.pattern,
    this.patternFlags,
    this.min,
    this.max,
    this.step,
    this.badges = const [],
  });

  factory SchemaMeta.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final pattern = asMap(map['pattern']);
    return SchemaMeta(
      defaultValue: map['default'],
      hasDefault: map.containsKey('default'),
      required: map['required'] == true,
      hidden: map['hidden'] == true,
      disabled: map['disabled'] == true,
      collapse: map['collapse'] == true,
      loose: map['loose'] == true,
      volatile: map['volatile'] == true,
      role: asString(map['role']),
      extra: map['extra'],
      title: LocalizedText.fromJson(map['title']),
      description: LocalizedText.fromJson(map['description']),
      comment: asString(map['comment']),
      link: asString(map['link']),
      pattern: asString(pattern?['source']),
      patternFlags: asString(pattern?['flags']),
      min: asNum(map['min']),
      max: asNum(map['max']),
      step: asNum(map['step']),
      badges: [for (final b in asListOrEmpty(map['badges'])) ?asString(asMap(b)?['text'])],
    );
  }

  final Object? defaultValue;
  final bool hasDefault;
  final bool required;
  final bool hidden;
  final bool disabled;

  final bool collapse;

  final bool loose;

  final bool volatile;

  final String? role;
  final Object? extra;

  final LocalizedText? title;
  final LocalizedText? description;
  final String? comment;
  final String? link;

  final String? pattern;
  final String? patternFlags;

  final num? min;
  final num? max;

  final num? step;

  final List<String> badges;
}

class SchemaNode {
  SchemaNode._(this.type, this.meta, {this.value, this.hasValue = false, this.bits = const {}});

  static Map<String, int> _readBits(Object? raw) => Map.unmodifiable({
    for (final entry in asMapOrEmpty(raw).entries)
      if (entry.value case final num mask when mask.isFinite) entry.key: mask.toInt().toSigned(32),
  });

  factory SchemaNode.unknown() => SchemaNode._('unknown', const SchemaMeta());

  factory SchemaNode.fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return SchemaNode.unknown();
    final refs = asMap(map['refs']);
    if (refs != null) {
      final nodes = <String, SchemaNode>{};
      for (final MapEntry(:key, :value) in refs.entries) {
        final raw = asMapOrEmpty(value);
        nodes[key] = SchemaNode._(
          asString(raw['type']) ?? 'unknown',
          SchemaMeta.fromJson(raw['meta']),
          value: raw['value'],
          hasValue: raw.containsKey('value'),
          bits: _readBits(raw['bits']),
        );
      }
      SchemaNode? ref(Object? uid) => uid == null ? null : nodes['$uid'];
      for (final MapEntry(:key, :value) in refs.entries) {
        final raw = asMapOrEmpty(value);
        final node = nodes[key]!;
        if (asMap(raw['dict']) case final dict?) {
          for (final MapEntry(key: name, value: uid) in dict.entries) {
            node._dict[name] = ref(uid) ?? SchemaNode.unknown();
          }
        }
        for (final uid in asListOrEmpty(raw['list'])) {
          node._list.add(ref(uid) ?? SchemaNode.unknown());
        }
        node._inner = ref(raw['inner']);
        node._sKey = ref(raw['sKey']);
      }
      return ref(map['uid']) ?? SchemaNode.unknown();
    }
    return SchemaNode._inline(map);
  }

  factory SchemaNode._inline(Map<String, Object?> raw) {
    final node = SchemaNode._(
      asString(raw['type']) ?? 'unknown',
      SchemaMeta.fromJson(raw['meta']),
      value: raw['value'],
      hasValue: raw.containsKey('value'),
      bits: _readBits(raw['bits']),
    );
    SchemaNode child(Object? json) => asMap(json) == null ? SchemaNode.unknown() : SchemaNode._inline(asMap(json)!);
    if (asMap(raw['dict']) case final dict?) {
      for (final MapEntry(:key, :value) in dict.entries) {
        node._dict[key] = child(value);
      }
    }
    for (final item in asListOrEmpty(raw['list'])) {
      node._list.add(child(item));
    }
    if (raw['inner'] != null) node._inner = child(raw['inner']);
    if (raw['sKey'] != null) node._sKey = child(raw['sKey']);
    return node;
  }

  final String type;
  final SchemaMeta meta;

  final Object? value;
  final bool hasValue;

  final Map<String, int> bits;

  final Map<String, SchemaNode> _dict = {};
  final List<SchemaNode> _list = [];
  SchemaNode? _inner;
  SchemaNode? _sKey;

  Map<String, SchemaNode> get dict => UnmodifiableMapView(_dict);

  List<SchemaNode> get list => UnmodifiableListView(_list);

  SchemaNode? get inner => _inner;

  SchemaNode? get sKey => _sKey;

  SchemaNode get effective {
    var node = this;
    for (var i = 0; i < 8 && (node.type == 'transform' || node.type == 'lazy') && node._inner != null; i++) {
      node = node._inner!;
    }
    return node;
  }

  bool get isNullConst => type == 'const' && value == null;

  bool get isSecret => meta.role == 'secret';

  bool get isCredentialRef => meta.role == 'credential-ref';

  List<SchemaNode> get members => [
    for (final m in _list)
      if (!m.effective.isNullConst) m.effective,
  ];

  bool get nullable => type == 'union' && _list.any((m) => m.effective.isNullConst);

  List<Object?>? get enumValues {
    final node = effective;
    if (node.type == 'const') return [node.value];
    if (node.type != 'union') return null;
    final members = node.members;
    if (members.isEmpty || members.any((m) => m.type != 'const')) return null;
    return [for (final m in members) m.value];
  }

  Map<String, SchemaNode>? get fields {
    final node = effective;
    if (node.type == 'object') return node.dict;
    if (node.type == 'intersect') {
      final merged = <String, SchemaNode>{};
      for (final member in node._list) {
        final f = member.fields;
        if (f == null) return null;
        merged.addAll(f);
      }
      return merged;
    }
    return null;
  }

  @override
  String toString() => 'SchemaNode($type)';
}


(bool, Object?) lookupPath(Object? root, List<String> path) {
  Object? node = root;
  for (final key in path) {
    if (node is Map) {
      if (!node.containsKey(key)) return (false, null);
      node = node[key];
    } else if (node is List) {
      final i = int.tryParse(key);
      if (i == null || i < 0 || i >= node.length) return (false, null);
      node = node[i];
    } else {
      return (false, null);
    }
  }
  return (true, node);
}

Map<String, Object?> withPath(Map<String, Object?>? root, List<String> path, Object? value) {
  if (path.isEmpty) return asMap(value) ?? {};
  final copy = Map<String, Object?>.of(root ?? const {});
  final head = path.first;
  if (path.length == 1) {
    copy[head] = value;
  } else {
    final child = copy[head];
    if (child is List) {
      final i = int.tryParse(path[1]);
      final list = List<Object?>.of(child);
      if (i != null && i >= 0 && i < list.length) {
        list[i] = path.length == 2 ? value : withPath(asMap(list[i]), path.sublist(2), value);
        copy[head] = list;
      }
    } else {
      copy[head] = withPath(asMap(child), path.sublist(1), value);
    }
  }
  return copy;
}

Map<String, Object?> withoutPath(Map<String, Object?>? root, List<String> path) {
  final copy = Map<String, Object?>.of(root ?? const {});
  if (path.isEmpty) return {};
  if (path.length == 1) {
    copy.remove(path.first);
    return copy;
  }
  final child = asMap(copy[path.first]);
  if (child == null) return copy;
  copy[path.first] = withoutPath(child, path.sublist(1));
  return copy;
}

bool jsonEquals(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !jsonEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}


class SettingsSecretSlot {
  const SettingsSecretSlot(this.path, {required this.set});

  final List<String> path;

  final bool set;
}

class SettingsNamespaceView {
  const SettingsNamespaceView({
    required this.ns,
    required this.schema,
    required this.value,
    required this.revision,
    this.base,
    this.user,
    this.autoGenerate = true,
    this.secrets = const [],
    this.writable = true,
  });

  factory SettingsNamespaceView.fromJson(Object? json, {bool writable = true}) {
    final map = asMapOrEmpty(json);
    return SettingsNamespaceView(
      ns: asString(map['ns']) ?? '',
      schema: SchemaNode.fromJson(map['schema']),
      value: asMapOrEmpty(map['value']),
      revision: asInt(map['revision']) ?? 0,
      base: asMap(map['base']),
      user: asMap(map['user']),
      autoGenerate: map['autoGenerate'] != false,
      secrets: [
        for (final s in asListOrEmpty(map['secrets']))
          if (asMap(s) case final slot?) SettingsSecretSlot(asStringList(slot['path']), set: slot['set'] == true),
      ],
      writable: writable,
    );
  }

  final String ns;
  final SchemaNode schema;

  final Map<String, Object?> value;

  final Map<String, Object?>? base;

  final Map<String, Object?>? user;
  final int revision;

  final bool autoGenerate;
  final List<SettingsSecretSlot> secrets;

  final bool writable;

  SettingsSection get section =>
      SettingsSection(ns: ns, value: value, revision: revision, writable: writable, user: user, base: base);

  SettingsNamespaceView copyWith({
    Map<String, Object?>? value,
    Map<String, Object?>? user,
    int? revision,
    List<SettingsSecretSlot>? secrets,
  }) => SettingsNamespaceView(
    ns: ns,
    schema: schema,
    value: value ?? this.value,
    revision: revision ?? this.revision,
    base: base,
    user: user ?? this.user,
    autoGenerate: autoGenerate,
    secrets: secrets ?? this.secrets,
    writable: writable,
  );
}

class SettingsDescription {
  const SettingsDescription({required this.namespaces, this.writable = true, this.hasDocument = false});

  factory SettingsDescription.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final writable = map['writable'] != false;
    return SettingsDescription(
      writable: writable,
      hasDocument: map['hasDocument'] == true,
      namespaces: {
        for (final n in asListOrEmpty(map['namespaces']))
          if (SettingsNamespaceView.fromJson(n, writable: writable) case final view when view.ns.isNotEmpty)
            view.ns: view,
      },
    );
  }

  final bool writable;

  final bool hasDocument;

  final Map<String, SettingsNamespaceView> namespaces;
}


class PluginInventoryEntry {
  const PluginInventoryEntry({
    required this.entryId,
    required this.moduleName,
    required this.enabled,
    this.meta,
    this.fiberPhase,
  });

  factory PluginInventoryEntry.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return PluginInventoryEntry(
      entryId: asString(map['entryId']) ?? '',
      moduleName: asString(map['moduleName']) ?? '',
      enabled: map['enabled'] == true,
      meta: PluginDisplayMeta.fromJson(map['meta']),
      fiberPhase: asString(map['fiberPhase']),
    );
  }

  final String entryId;

  final String moduleName;
  final PluginDisplayMeta? meta;

  final bool enabled;

  final String? fiberPhase;

  String get rowId => entryId.startsWith('include:') ? entryId.substring('include:'.length) : entryId;
}

class PresetPluginRow {
  const PresetPluginRow({
    required this.moduleName,
    required this.enabled,
    this.entryId,
    this.meta,
    this.conditional = false,
    this.condition,
    this.fiberPhase,
  });

  factory PresetPluginRow.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return PresetPluginRow(
      entryId: asString(map['entryId']),
      moduleName: asString(map['moduleName']) ?? '',
      enabled: map['enabled'] == true,
      conditional: map['enabled'] == 'conditional',
      condition: asString(map['condition']),
      meta: PluginDisplayMeta.fromJson(map['meta']),
      fiberPhase: asString(map['fiberPhase']),
    );
  }

  final String? entryId;
  final String moduleName;
  final PluginDisplayMeta? meta;
  final bool enabled;

  final bool conditional;

  final String? condition;
  final String? fiberPhase;
}

class PresetPlugins {
  const PresetPlugins({required this.id, this.name, this.isDefault = false, this.broken, this.rows = const []});

  factory PresetPlugins.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return PresetPlugins(
      id: asString(map['id']) ?? '',
      name: asString(map['name']),
      isDefault: map['isDefault'] == true,
      broken: asString(map['broken']),
      rows: [for (final r in asListOrEmpty(map['rows'])) PresetPluginRow.fromJson(r)],
    );
  }

  final String id;
  final String? name;
  final bool isDefault;

  final String? broken;
  final List<PresetPluginRow> rows;
}

class PluginInventory {
  const PluginInventory({required this.entries, this.presets = const [], this.managementAvailable = false});

  factory PluginInventory.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return PluginInventory(
      managementAvailable: map['managementAvailable'] == true,
      entries: [
        for (final e in asListOrEmpty(map['entries']))
          if (PluginInventoryEntry.fromJson(e) case final entry when entry.entryId.isNotEmpty) entry,
      ],
      presets: [
        for (final p in asListOrEmpty(map['agentPresets']))
          if (PresetPlugins.fromJson(p) case final preset when preset.id.isNotEmpty) preset,
      ],
    );
  }

  factory PluginInventory.fromEntries(List<PluginEntry> entries) => PluginInventory(
    entries: [
      for (final e in entries)
        if (e.entryId.isNotEmpty)
          PluginInventoryEntry(
            entryId: e.entryId,
            moduleName: e.moduleName,
            enabled: e.enabled,
            meta: e.meta,
            fiberPhase: e.fiberPhase,
          ),
    ],
  );

  final bool managementAvailable;

  final List<PluginInventoryEntry> entries;

  final List<PresetPlugins> presets;
}


extension EngineSettingsApi on DshClient {
  Future<SettingsDescription> describeSettings() async {
    final read = tryBackgroundListRead(BackgroundListKind.settings);
    if (read != null) return (await read) as SettingsDescription;
    return SettingsDescription.fromJson(await rpc.call('settings/describe'));
  }

  Future<SettingsNamespaceView> mutateSettingsView(
    String ns,
    List<SettingsOp> ops, {
    int? expectedRevision,
    bool writable = true,
  }) async {
    final result = await rpc.call('settings/mutate', {
      'ns': ns,
      'ops': [for (final op in ops) op.toJson()],
      'expectedRevision': ?expectedRevision,
    });
    return SettingsNamespaceView.fromJson(result, writable: writable);
  }

  Future<PluginInventory> pluginInventory() async {
    final read = tryBackgroundListRead(BackgroundListKind.inventory);
    if (read != null) return (await read) as PluginInventory;
    return PluginInventory.fromJson(await rpc.call('pluginInventory/list'));
  }
}
