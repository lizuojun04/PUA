library;

import 'carrier.dart';
import 'connection.dart';
import 'dsh_go_api.dart';
import 'engine_settings_api.dart';
import 'errors.dart';
import 'features_api.dart';
import 'json.dart';
import 'plugins_api.dart';
import 'session_api.dart';

const dshGoPluginConfigPath = '/pua/v1/plugin-config';

String dshGoPluginConfigEntryPath(String entryId) => '$dshGoPluginConfigPath/${Uri.encodeComponent(entryId)}';

class PluginConfigEntrySummary {
  const PluginConfigEntrySummary({
    required this.entryId,
    this.package,
    this.label,
    this.state = 'active',
    this.configurable = false,
    this.reason,
    this.owner,
    this.bundle,
    this.kind,
    this.source,
    this.writable,
  });

  static PluginConfigEntrySummary? fromJson(Object? json) {
    final map = asMap(json);
    final entryId = asString(map?['entryId']);
    if (map == null || entryId == null || entryId.isEmpty) return null;
    return PluginConfigEntrySummary(
      entryId: entryId,
      package: asString(map['package']),
      label: LocalizedText.fromJson(map['label']),
      state: asString(map['state']) ?? 'active',
      configurable: map['configurable'] == true,
      reason: asString(map['reason']),
      owner: asString(map['owner']),
      bundle: asString(map['bundle']),
      kind: asString(map['kind']),
      source: asString(map['source']),
      writable: switch (map['writable']) {
        final bool writable => writable,
        _ => null,
      },
    );
  }

  final String entryId;
  final String? package;

  final LocalizedText? label;

  final String state;

  final bool configurable;

  final String? reason;

  final String? owner;

  final String? bundle;

  final String? kind;

  final String? source;

  final bool? writable;
}

class PluginConfigSecretFact {
  const PluginConfigSecretFact(this.path, {this.configured = false, this.credentialRef, this.writable = false});

  static PluginConfigSecretFact? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final path = asStringList(map['path']);
    if (path.isEmpty) return null;
    final ref = asString(map['credentialRef']) ?? asString(map['ref']) ?? asString(asMap(map['binding'])?['ref']);
    final writable = map['writable'];
    return PluginConfigSecretFact(
      path,
      configured: map['configured'] == true || map['set'] == true,
      credentialRef: ref,
      writable: writable is bool ? writable && ref != null : ref != null,
    );
  }

  final List<String> path;
  final bool configured;

  final String? credentialRef;
  final bool writable;
}

class PluginConfigEntryDetail {
  const PluginConfigEntryDetail({
    required this.entryId,
    required this.revision,
    required this.schema,
    this.value = const {},
    this.base,
    this.user,
    this.secrets = const [],
    this.writable = true,
  });

  static PluginConfigEntryDetail? fromJson(Object? json) {
    var map = asMap(json);
    if (map != null && map['entryId'] == null && asMap(map['entry']) != null) map = asMap(map['entry']);
    if (map == null || map['v'] != 1) return null;
    final entryId = asString(map['entryId']);
    final revision = map['revision'];
    if (entryId == null || entryId.isEmpty || revision is! String || asMap(map['schema']) == null) return null;
    return PluginConfigEntryDetail(
      entryId: entryId,
      revision: revision,
      schema: SchemaNode.fromJson(map['schema']),
      value: asMapOrEmpty(map['value']),
      base: asMap(map['base']),
      user: asMap(map['user']),
      secrets: [for (final s in asListOrEmpty(map['secrets'])) ?PluginConfigSecretFact.fromJson(s)],
      writable: map['writable'] == true,
    );
  }

  final String entryId;

  final String revision;
  final SchemaNode schema;
  final Map<String, Object?> value;
  final Map<String, Object?>? base;
  final Map<String, Object?>? user;
  final List<PluginConfigSecretFact> secrets;
  final bool writable;

  SettingsNamespaceView get view => SettingsNamespaceView(
    ns: entryId,
    schema: schema,
    value: value,
    base: base,
    user: user,
    revision: 0,
    secrets: [for (final s in secrets) SettingsSecretSlot(s.path, set: s.configured)],
    writable: writable,
  );
}

extension PluginConfigBridgeApi on DshClient {
  DshConnection get _bridge => (carrier as DshHttpCarrier).connection;

  Future<List<PluginConfigEntrySummary>?> listPluginConfig({Duration timeout = const Duration(seconds: 10)}) async {
    if (!canReachDshGo) return null;
    final response = await _bridge.get(dshGoPluginConfigPath, timeout: timeout);
    if (response.statusCode == 404 && _codeOf(response) == null) return null;
    if (response.statusCode != 200) throw pluginConfigHttpError(dshGoPluginConfigPath, response);
    final json = tryDecodeJson(response.text);
    final list = json is List ? json : asMap(json)?['entries'];
    if (list is! List) throw const DshProtocolException('$dshGoPluginConfigPath: not an entry list');
    return [for (final e in list) ?PluginConfigEntrySummary.fromJson(e)];
  }

  Future<PluginConfigEntryDetail> readPluginConfig(
    String entryId, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final path = dshGoPluginConfigEntryPath(entryId);
    final response = await _bridge.get(path, timeout: timeout);
    return _detail(path, response);
  }

  Future<PluginConfigEntryDetail> writePluginConfig(
    String entryId, {
    required String revision,
    required List<SettingsOp> ops,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final path = dshGoPluginConfigEntryPath(entryId);
    final response = await _bridge.postJson(path, {
      'revision': revision,
      'ops': [for (final op in ops) op.toJson()],
    }, timeout: timeout);
    return _detail(path, response);
  }

  PluginConfigEntryDetail _detail(String path, DshHttpResponse response) {
    if (response.statusCode != 200) throw pluginConfigHttpError(path, response);
    final detail = PluginConfigEntryDetail.fromJson(tryDecodeJson(response.text));
    if (detail == null) throw DshProtocolException('$path: not a plugin-config entry');
    return detail;
  }
}

Map<String, Object?>? _errorOf(DshHttpResponse response) {
  final body = asMap(tryDecodeJson(response.text));
  return asMap(body?['error']) ?? body;
}

String? _codeOf(DshHttpResponse response) => asString(_errorOf(response)?['code']);

DshRemoteException pluginConfigHttpError(String path, DshHttpResponse response) {
  final error = _errorOf(response);
  final code = asString(error?['code']);
  final field = asStringList(error?['path']);
  return DshRemoteException(
    code == null ? 'plugin-config/http-${response.statusCode}' : 'plugin-config/$code',
    asString(error?['message']) ?? '$path: HTTP ${response.statusCode}',
    {'route': path, 'status': response.statusCode, if (field.isNotEmpty) 'path': field},
  );
}
